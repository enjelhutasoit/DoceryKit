#if os(macOS)
import XCTest
@testable import DoceryKit

final class HTTPWorkflowTests: XCTestCase {
    @MainActor
    func testLostAcknowledgementThenLateCancelAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let server = Process()
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.currentDirectoryURL = repo.appendingPathComponent("Server")
        server.arguments = ["python3", "-c", """
            import sys
            from service import Service
            with Service(sys.argv[1], 0, faults=True) as server:
                print(server.server_port, flush=True)
                server.serve_forever()
            """, root.appendingPathComponent("server").path]
        server.standardOutput = output
        try server.run()
        defer { if server.isRunning { server.terminate() }; server.waitUntilExit() }
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let port = try XCTUnwrap(Int(line.trimmingCharacters(in: .whitespacesAndNewlines)))
        let endpoint = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
        let store = root.appendingPathComponent("client")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["X-Demo-Fault": "lose-first-ack"]
        let client = try DocumentClient(serverURL: endpoint, storage: store,
                                        session: URLSession(configuration: configuration)) { "local-harbor-only" }
        let fixture = repo.appendingPathComponent("Example/Fixtures/Harbor-Survey.pdf")
        let draft = try await client.stage(fixture)
        // Some URL loading stacks transparently retransmit a replayable request after EOF.
        // Both outcomes must converge on the same server-side receipt.
        do { _ = try await client.submit(draft.id) }
        catch { XCTAssertEqual(error as? DocumentError, .unavailable) }
        let receipt = try await client.submit(draft.id)
        await client.cancel(draft.id)
        let again = try await client.submit(draft.id)
        XCTAssertEqual(again, receipt)
        let reopened = try DocumentClient(serverURL: endpoint, storage: store) { "local-harbor-only" }
        let page = try await reopened.list()
        XCTAssertEqual(page.items, [receipt])
        let bytes = try await reopened.download(receipt)
        XCTAssertEqual(try Data(contentsOf: bytes), try Data(contentsOf: fixture))
        try await reopened.releasePreview(bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bytes.path))
        let renamed = try await reopened.rename(receipt.id, to: "Fictional pier")
        XCTAssertEqual(renamed.name, "Fictional pier")
        try await reopened.delete(receipt.id)
        do { _ = try await reopened.rename(receipt.id, to: "Missing"); XCTFail("Renamed missing file") }
        catch { XCTAssertEqual(error as? DocumentError, .missing) }
        do { try await reopened.delete(receipt.id); XCTFail("Deleted missing file twice") }
        catch { XCTAssertEqual(error as? DocumentError, .missing) }
    }
}
#endif
