import Foundation
import DoceryKit

@main
struct AdoptionProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 3,
              let server = URL(string: CommandLine.arguments[1]) else { throw DocumentError.invalidResponse }
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let client = try DocumentClient(serverURL: server, storage: temporary) { "local-harbor-only" }
        let draft = try await client.stage(fixture)
        let accepted = try await client.submit(draft.id)
        await client.cancel(draft.id)
        let repeated = try await client.submit(draft.id)
        guard repeated.id == accepted.id else { throw DocumentError.invalidResponse }
        let page = try await client.list()
        guard page.items == [accepted] else { throw DocumentError.invalidResponse }
        let copy = try await client.download(accepted)
        guard try Data(contentsOf: copy) == Data(contentsOf: fixture) else { throw DocumentError.invalidResponse }
        try await client.releasePreview(copy)
        _ = try await client.rename(accepted.id, to: "Reviewed harbor survey")
        try await client.delete(accepted.id)
        let empty = try await client.list()
        guard empty.items.isEmpty else { throw DocumentError.invalidResponse }
        print("Verified upload, receipt, late cancellation, list, bytes, rename and delete.")
    }
}
