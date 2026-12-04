import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Use one client and a private storage directory for each endpoint/customer pair.
public actor DocumentClient {
    public static let defaultLimit: Int64 = 20 * 1024 * 1024
    public typealias CredentialProvider = @Sendable () async throws -> String

    let endpoint: URL
    let session: URLSession
    let credentials: CredentialProvider
    let limit: Int64
    let staging: URL
    let previews: URL
    var transfers = 0
    private var uploads: [UUID: Upload] = [:]
    private var listeners: [UUID: AsyncStream<[Upload]>.Continuation] = [:]
    private var attempts: [UUID: (UUID, Task<Document, Error>)] = [:]

    public init(serverURL: URL, storage: URL, maximumBytes: Int64 = DocumentClient.defaultLimit,
                session: URLSession? = nil, credentials: @escaping CredentialProvider) throws {
        guard maximumBytes > 0, ["http", "https"].contains(serverURL.scheme),
              serverURL.host != nil else { throw DocumentError.invalidResponse }
        endpoint = serverURL.appendingPathComponent("documents")
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
        self.credentials = credentials
        limit = maximumBytes
        staging = storage.appendingPathComponent("drafts", isDirectory: true)
        previews = storage.appendingPathComponent("previews", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            if fm.fileExists(atPath: previews.path) { try fm.removeItem(at: previews) }
            try fm.createDirectory(at: previews, withIntermediateDirectories: true)
            for dir in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) {
                guard let draft = try? JSONDecoder().decode(UploadDraft.self, from: Data(contentsOf: dir.appendingPathComponent("draft.json"))),
                      draft.id.uuidString == dir.lastPathComponent else {
                    try fm.removeItem(at: dir)
                    continue
                }
                let exists = fm.fileExists(atPath: dir.appendingPathComponent("body").path)
                uploads[draft.id] = Upload(draft: draft, state: exists ? .pending : .failed(.inaccessible))
            }
        } catch { throw DocumentError.inaccessible }
    }

    public func changes() -> AsyncStream<[Upload]> {
        let id = UUID()
        let (stream, sink) = AsyncStream<[Upload]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        listeners[id] = sink
        sink.yield(snapshot)
        sink.onTermination = { [weak self] _ in Task { await self?.removeListener(id) } }
        return stream
    }

    private func removeListener(_ id: UUID) { listeners[id] = nil }
    private var snapshot: [Upload] { uploads.values.sorted { $0.id.uuidString < $1.id.uuidString } }
    private func publish() {
        let value = snapshot
        for sink in listeners.values { sink.yield(value) }
    }

    private func directory(_ id: UUID) -> URL { staging.appendingPathComponent(id.uuidString) }

    /// Stage while permission to the picker URL is valid. A complete manifest commits the copy.
    @discardableResult
    public func stage(_ source: URL) throws -> UploadDraft {
        let fm = FileManager.default
        #if canImport(Darwin)
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        #endif
        let id = UUID()
        let dir = directory(id)
        do {
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw DocumentError.inaccessible
            }
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let file = dir.appendingPathComponent("body")
            guard fm.createFile(atPath: file.path, contents: nil) else { throw DocumentError.inaccessible }
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            var size: Int64 = 0
            var prefix = Data()
            while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
                try Task.checkCancellation()
                size += Int64(bytes.count)
                guard size <= limit else { throw DocumentError.tooLarge(limit) }
                if prefix.count < 8 { prefix.append(bytes.prefix(8 - prefix.count)) }
                try output.write(contentsOf: bytes)
            }
            let type = try DocumentFormat.detect(name: source.lastPathComponent, prefix: prefix)
            let draft = UploadDraft(id: id, name: source.lastPathComponent, size: size, type: type)
            try JSONEncoder().encode(draft).write(to: dir.appendingPathComponent("draft.json"), options: .atomic)
            uploads[id] = Upload(draft: draft, state: .pending)
            publish()
            return draft
        } catch {
            try? fm.removeItem(at: dir)
            throw (error as? DocumentError) ?? .inaccessible
        }
    }

    /// A decoded acknowledgement wins a cancel race. An ambiguous outcome keeps the original request ID.
    @discardableResult
    public func submit(_ id: UUID) async throws -> Document {
        guard let upload = uploads[id] else { throw DocumentError.missing }
        if case .submitted(let doc) = upload.state { return doc }
        guard attempts[id] == nil, transfers < 2 else { throw DocumentError.busy }
        let draft = upload.draft
        let file = directory(id).appendingPathComponent("body")
        let generation = UUID()
        let task = Task<Document, Error> {
            guard FileManager.default.fileExists(atPath: file.path) else { throw DocumentError.inaccessible }
            var request = try await self.request(endpoint, method: "POST")
            request.setValue(draft.type.mime, forHTTPHeaderField: "Content-Type")
            request.setValue(id.uuidString, forHTTPHeaderField: "Idempotency-Key")
            request.setValue(Data(draft.name.utf8).base64EncodedString(), forHTTPHeaderField: "X-Name-B64")
            let delegate = TransferDelegate { [weak self] bytes in
                Task { await self?.progress(id, generation: generation, sent: bytes) }
            }
            try Task.checkCancellation()
            let (data, response) = try await session.upload(for: request, fromFile: file, delegate: delegate)
            try check(response)
            let document = try decode(Document.self, data)
            guard document.size == draft.size, document.type == draft.type else { throw DocumentError.invalidResponse }
            return document
        }
        transfers += 1
        attempts[id] = (generation, task)
        uploads[id]?.state = .uploading(sent: 0, total: draft.size)
        publish()
        defer { transfers -= 1; attempts[id] = nil; publish() }
        do {
            let doc = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            uploads[id]?.state = .submitted(doc)
            try? FileManager.default.removeItem(at: directory(id))
            return doc
        } catch {
            let problem = Self.problem(error)
            uploads[id]?.state = .failed(problem)
            throw problem
        }
    }

    private func progress(_ id: UUID, generation: UUID, sent: Int64) {
        guard attempts[id]?.0 == generation, case .uploading(let old, let total) = uploads[id]?.state,
              sent > old else { return }
        uploads[id]?.state = .uploading(sent: min(sent, total), total: total)
        publish()
    }

    public func cancel(_ id: UUID) { attempts[id]?.1.cancel() }

    public func discard(_ id: UUID) throws {
        guard attempts[id] == nil else { throw DocumentError.busy }
        let dir = directory(id)
        do {
            if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        } catch { throw DocumentError.inaccessible }
        uploads[id] = nil
        publish()
    }

    func request(_ url: URL, method: String) async throws -> URLRequest {
        let token: String
        do { token = try await credentials() } catch { throw DocumentError.unauthorized }
        guard !token.isEmpty else { throw DocumentError.unauthorized }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw DocumentError.invalidResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw DocumentError.unauthorized
        case 404, 410: throw DocumentError.missing
        case 409: throw DocumentError.conflict
        case 413: throw DocumentError.tooLarge(limit)
        case 415: throw DocumentError.unsupported
        case 422: throw DocumentError.invalidName
        default: throw DocumentError.server(http.statusCode)
        }
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw DocumentError.invalidResponse }
    }

    static func problem(_ error: Error) -> DocumentError {
        if let typed = error as? DocumentError { return typed }
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
        return .unavailable
    }
}

final class TransferDelegate: NSObject, URLSessionTaskDelegate {
    private let progress: @Sendable (Int64) -> Void
    init(progress: @escaping @Sendable (Int64) -> Void = { _ in }) { self.progress = progress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress(totalBytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
