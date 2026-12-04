import XCTest

@MainActor
final class WorkflowTests: XCTestCase {
    private let name = "Harbor-Survey.pdf"

    // The loopback test driver owns its own disposable store and the selected simulator.
    private func signal(_ event: String) async throws {
        let url = try XCTUnwrap(URL(string: "http://localhost:8766/" + event))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
    }

    private func selectFixture(_ app: XCUIApplication) throws {
        let upload = app.buttons["Upload document"]
        XCTAssertTrue(upload.waitForExistence(timeout: 15))
        upload.tap()
        let item = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Harbor-Survey")
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 15), "Fictional PDF must be visible in Files")
        item.tap()
        let open = app.buttons["Open"]
        if open.waitForExistence(timeout: 1), open.isHittable { open.tap() }
        XCTAssertTrue(app.buttons["Submit"].waitForExistence(timeout: 10))
    }

    func testPickerSubmitRelaunchAndPreview() async throws {
        continueAfterFailure = false
        try await signal("reset")
        let app = XCUIApplication()
        app.launch()
        try await signal("record")
        try selectFixture(app)
        app.buttons["Submit"].tap()
        let row = app.buttons["Preview " + name]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        try await signal("screenshot")
        app.terminate()
        try await signal("restart")
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 15), "Quick Look should open")
        try await signal("finish")
    }

    func testStoppedServerAllowsManualRetry() async throws {
        continueAfterFailure = false
        try await signal("reset")
        let app = XCUIApplication()
        app.launch()
        try selectFixture(app)
        try await signal("offline")
        app.buttons["Submit"].tap()
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 35))
        try await signal("online")
        retry.tap()
        let row = app.buttons["Preview " + name]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        try await signal("verify")
    }
}
