import XCTest
@testable import DoceryKit

private actor CredentialGate {
    private var resume: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    func token() async -> String {
        await withCheckedContinuation { continuation in
            resume = continuation
            entered?.resume()
            entered = nil
        }
        return "local-test"
    }

    func waitForRequest() async {
        if resume != nil { return }
        await withCheckedContinuation { entered = $0 }
    }

    func release() {
        resume?.resume()
        resume = nil
    }
}

final class CancellationTests: XCTestCase {
    @MainActor
    func testCancelBeforeTransferKeepsDraftAndRequestID() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = CredentialGate()
        let client = try DocumentClient(serverURL: XCTUnwrap(URL(string: "http://localhost:8765")),
                                        storage: root) { await gate.token() }
        let source = root.appendingPathComponent("Fiction.pdf")
        try Data("%PDF-".utf8).write(to: source)
        let draft = try await client.stage(source)
        let transfer = Task { try await client.submit(draft.id) }
        await gate.waitForRequest()
        await client.cancel(draft.id)
        await gate.release()
        do { _ = try await transfer.value; XCTFail("Expected cancellation") }
        catch { XCTAssertEqual(error as? DocumentError, .cancelled) }
        var iterator = await client.changes().makeAsyncIterator()
        let value = await iterator.next()?.first
        XCTAssertEqual(value?.draft.id, draft.id)
        XCTAssertEqual(value?.state, .failed(.cancelled))
    }
}
