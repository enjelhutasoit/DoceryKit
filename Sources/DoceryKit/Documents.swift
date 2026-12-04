import Foundation

public struct DocumentID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    private enum CodingKeys: String, CodingKey { case rawValue }

    public init(from decoder: Decoder) throws {
        // HTTP receipts use a string. Older SDK-encoded values wrap the UUID in rawValue.
        if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            rawValue = try fields.decode(UUID.self, forKey: .rawValue)
        } else {
            rawValue = try decoder.singleValueContainer().decode(UUID.self)
        }
    }
}

public struct Document: Codable, Identifiable, Equatable, Sendable {
    public let id: DocumentID
    public let name: String
    public let size: Int64
    public let type: DocumentFormat
}

public enum DocumentFormat: String, Codable, CaseIterable, Sendable {
    case pdf, jpeg, png

    var mime: String {
        switch self {
        case .pdf: "application/pdf"
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        }
    }

    static func detect(name: String, prefix: Data) throws -> Self {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf" where prefix.starts(with: "%PDF-".utf8): return .pdf
        case "jpg", "jpeg":
            if prefix.starts(with: [0xff, 0xd8, 0xff]) { return .jpeg }
        case "png" where prefix.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]): return .png
        default: break
        }
        throw DocumentError.unsupported
    }
}

public enum DocumentError: Error, LocalizedError, Equatable, Sendable {
    case inaccessible, unsupported, tooLarge(Int64), unavailable, unauthorized
    case missing, invalidName, conflict, server(Int), invalidResponse, busy, cancelled

    public var errorDescription: String? {
        switch self {
        case .inaccessible: "Open the file in Files, then choose it again."
        case .unsupported: "Choose a PDF, JPEG or PNG with a matching file extension."
        case .tooLarge(let bytes): "Choose a file no larger than \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary))."
        case .unavailable: "Connection lost. Check the service and tap Retry."
        case .unauthorized: "Access expired. Ask the host app to refresh your credentials."
        case .missing: "Document unavailable. Refresh the list."
        case .invalidName: "Enter a name between 1 and 200 characters without slashes or control characters."
        case .conflict: "This request ID belongs to a different file. Select the file again."
        case .server(let status): "Server returned HTTP \(status). Try again when the service is available."
        case .invalidResponse: "The service returned an unexpected response. Refresh and try again."
        case .busy: "Two transfers are active. Try again when one finishes."
        case .cancelled: "Transfer stopped. Retry to confirm whether the server accepted it."
        }
    }
}

public struct UploadDraft: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let size: Int64
    public let type: DocumentFormat
}

public enum UploadState: Equatable, Sendable {
    case pending, uploading(sent: Int64, total: Int64), failed(DocumentError), submitted(Document)
}

public struct Upload: Identifiable, Equatable, Sendable {
    public let draft: UploadDraft
    public var id: UUID { draft.id }
    public internal(set) var state: UploadState
}

public struct DocumentPage: Codable, Sendable {
    public let items: [Document]
    public let next: Int?
}
