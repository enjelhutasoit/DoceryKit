import XCTest
@testable import DoceryKit

final class StagingTests: XCTestCase {
    @MainActor
    func testLimitAndRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try XCTUnwrap(URL(string: "http://localhost:8765"))
        let store = root.appendingPathComponent("customer")
        let client = try DocumentClient(serverURL: url, storage: store, maximumBytes: 5) { "test" }
        let source = root.appendingPathComponent("fiction.pdf")
        try Data("%PDF-".utf8).write(to: source)
        let draft = try await client.stage(source)
        try Data("%PDF-x".utf8).write(to: source)
        do { _ = try await client.stage(source); XCTFail("Accepted oversized file") }
        catch { XCTAssertEqual(error as? DocumentError, .tooLarge(5)) }
        let reopened = try DocumentClient(serverURL: url, storage: store) { "test" }
        var events = await reopened.changes().makeAsyncIterator()
        let recovered = await events.next()
        XCTAssertEqual(recovered?.first?.draft, draft)
        try await reopened.discard(draft.id)
        let empty = await events.next()
        XCTAssertEqual(empty, [])
    }
}
