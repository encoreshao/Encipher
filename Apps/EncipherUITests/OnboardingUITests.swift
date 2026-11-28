import XCTest

final class OnboardingUITests: XCTestCase {
    private let password = "correct horse battery"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateVaultAddLoginLockAndUnlock() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetVaultForUITests"]
        app.launch()

        let masterPassword = app.secureTextFields["Master password"]
        XCTAssertTrue(masterPassword.waitForExistence(timeout: 10))
        masterPassword.tap()
        masterPassword.typeText(password)
        let confirmation = app.secureTextFields["Confirm master password"]
        confirmation.tap()
        confirmation.typeText(password)
        snapshot(app, "1-create-vault")
        app.buttons["Create Vault"].tap()

        XCTAssertTrue(app.staticTexts["Your Recovery Key"].waitForExistence(timeout: 30))
        snapshot(app, "2-recovery-key")
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.buttons["Continue"].tap()

        let newItem = app.buttons["New Item"]
        XCTAssertTrue(newItem.waitForExistence(timeout: 10))
        snapshot(app, "3-empty-vault")
        newItem.tap()

        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("GitHub")
        let username = app.textFields["Username or email"]
        username.tap()
        username.typeText("octocat")
        let site = app.textFields["example.com"]
        site.tap()
        site.typeText("github.com")
        snapshot(app, "4-new-login")
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 10))
        snapshot(app, "5-vault-with-item")

        app.buttons["Lock"].tap()
        let unlockField = app.secureTextFields["Master password"]
        XCTAssertTrue(unlockField.waitForExistence(timeout: 10))
        snapshot(app, "6-locked")
        unlockField.tap()
        unlockField.typeText(password)
        app.buttons["Unlock"].tap()

        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 30))
        snapshot(app, "7-unlocked")
    }

    @MainActor
    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
