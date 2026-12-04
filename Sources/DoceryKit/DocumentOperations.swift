import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension DocumentClient {
    public func list(after: Int? = nil, count: Int = 25) async throws -> DocumentPage {
        guard (1...100).contains(count), (after ?? 0) >= 0,
              var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw DocumentError.invalidResponse
        }
        parts.queryItems = [URLQueryItem(name: "limit", value: String(count)),
                            URLQueryItem(name: "after", value: String(after ?? 0))]
        guard let url = parts.url else { throw DocumentError.invalidResponse }
        let data = try await metadata(request(url, method: "GET"))
        return try decode(DocumentPage.self, data)
    }

    public func rename(_ id: DocumentID, to name: String) async throws -> Document {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(trimmed.unicodeScalars.count),
              trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\").union(.controlCharacters)) == nil
        else { throw DocumentError.invalidName }
        var req = try await request(object(id), method: "PATCH")
        req.httpBody = try JSONEncoder().encode(["name": trimmed])
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try decode(Document.self, await metadata(req))
    }

    public func delete(_ id: DocumentID) async throws {
        _ = try await metadata(request(object(id), method: "DELETE"))
    }

    /// Each download has a unique preview URL. Release it after the preview dismisses.
    public func download(_ document: Document) async throws -> URL {
        guard transfers < 2 else { throw DocumentError.busy }
        transfers += 1
        defer { transfers -= 1 }
        let req = try await request(object(document.id), method: "GET")
        do {
            let (file, response) = try await session.download(for: req, delegate: TransferDelegate())
            defer { try? FileManager.default.removeItem(at: file) }
            try check(response)
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, Int64(size) == document.size else { throw DocumentError.invalidResponse }
            let url = previews.appendingPathComponent(UUID().uuidString).appendingPathExtension(document.type.rawValue)
            do { try FileManager.default.moveItem(at: file, to: url) }
            catch { throw DocumentError.inaccessible }
            return url
        } catch { throw Self.problem(error) }
    }

    public func releasePreview(_ url: URL) throws {
        guard url.deletingLastPathComponent().standardizedFileURL.path == previews.standardizedFileURL.path else {
            throw DocumentError.inaccessible
        }
        do { try FileManager.default.removeItem(at: url) }
        catch { throw DocumentError.inaccessible }
    }

    private func object(_ id: DocumentID) -> URL { endpoint.appendingPathComponent(id.rawValue.uuidString) }

    private func metadata(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request, delegate: TransferDelegate())
            try check(response)
            return data
        } catch { throw Self.problem(error) }
    }
}
