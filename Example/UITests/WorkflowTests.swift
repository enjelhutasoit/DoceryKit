import XCTest

@MainActor
final class WorkflowTests: XCTestCase {
    private let fixtureName = "Harbor-Survey.pdf"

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
        if !item.waitForExistence(timeout: 5) {
            // Files may start in Recents or at the device root on a fresh simulator.
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists && browse.isHittable { browse.tap() }
            let locations = app.descendants(matching: .any)
            for label in ["On My iPhone", "On My iPad", "Docery Demo"] {
                if item.exists { break }
                let location = locations.matching(NSPredicate(format: "label == %@", label)).firstMatch
                if location.waitForExistence(timeout: 1) && location.isHittable { location.tap() }
            }
        }
        XCTAssertTrue(item.waitForExistence(timeout: 15), "Files picker hierarchy: " + app.debugDescription)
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
        let row = app.buttons["Preview " + fixtureName]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        try await signal("screenshot")
        app.terminate()
        try await signal("restart")
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        // Verify the downloaded PDF rendered, independently of Quick Look's toolbar labels.
        let documentText = app.staticTexts["Fictional document - North Quay field notes."]
        XCTAssertTrue(documentText.waitForExistence(timeout: 15), "Quick Look hierarchy: " + app.debugDescription)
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
        let row = app.buttons["Preview " + fixtureName]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        try await signal("verify")
    }
}
