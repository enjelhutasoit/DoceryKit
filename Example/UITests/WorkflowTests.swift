import XCTest

final class WorkflowTests: XCTestCase {
    func testLaunch() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["My documents"].waitForExistence(timeout: 10))
    }
}
