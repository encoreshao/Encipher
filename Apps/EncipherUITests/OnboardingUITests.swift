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

        let masterPassword = app.secureTextFields["createVault.password"]
        XCTAssertTrue(masterPassword.waitForExistence(timeout: 10))
        press(masterPassword)
        masterPassword.typeText(password)
        let confirmation = app.secureTextFields["createVault.confirmation"]
        press(confirmation)
        confirmation.typeText(password)
        snapshot(app, "1-create-vault")
        press(app.buttons["Create Vault"])

        XCTAssertTrue(app.staticTexts["Your Recovery Key"].waitForExistence(timeout: 30))
        snapshot(app, "2-recovery-key")
        confirmRecoveryKeyWrittenDown(app)
        press(app.buttons["Continue"])

        let newItem = app.buttons["New Item"].firstMatch
        XCTAssertTrue(newItem.waitForExistence(timeout: 10))
        snapshot(app, "3-empty-vault")
        #if os(macOS)
        XCTAssertGreaterThanOrEqual(app.outlines["Sidebar"].firstMatch.frame.width, 220, "Sidebar is too narrow")
        #endif
        press(newItem)

        let title = app.textFields["item.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        press(title)
        title.typeText("GitHub")
        let username = app.textFields["item.username"]
        press(username)
        username.typeText("octocat")
        let site = app.textFields["item.website.0"]
        press(site)
        site.typeText("github.com")
        snapshot(app, "4-new-login")
        press(app.buttons["Save"])

        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 10))
        snapshot(app, "5-vault-with-item")

        press(app.buttons["Lock"].firstMatch)
        let unlockField = app.secureTextFields["unlock.secret"]
        XCTAssertTrue(unlockField.waitForExistence(timeout: 10))
        snapshot(app, "6-locked")
        press(unlockField)
        unlockField.typeText(password)
        press(app.buttons["Unlock"])

        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 30))
        snapshot(app, "7-unlocked")
    }

    @MainActor
    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    @MainActor
    private func confirmRecoveryKeyWrittenDown(_ app: XCUIApplication) {
        #if os(macOS)
        app.checkBoxes.firstMatch.click()
        #else
        // Tapping the switch's centre lands on its label, which doesn't toggle it.
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        #endif
    }

    @MainActor
    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
