import XCTest

final class OnboardingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateVaultAddLoginLockAndUnlock() {
        let app = launchFreshApp()
        createVault(in: app, snapshots: true)
        snapshot(app, "3-empty-vault")
        #if os(macOS)
        XCTAssertGreaterThanOrEqual(app.outlines["Sidebar"].firstMatch.frame.width, 220, "Sidebar is too narrow")
        #endif
        press(app.buttons["New Item"].firstMatch)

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

        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10), "Saving should open the new item")
        showList(in: app)
        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 10))
        snapshot(app, "5-vault-with-item")

        press(app.buttons["Lock"].firstMatch)
        let unlockField = app.secureTextFields["unlock.secret"]
        XCTAssertTrue(unlockField.waitForExistence(timeout: 10))
        snapshot(app, "6-locked")
        press(unlockField)
        unlockField.typeText(testMasterPassword)
        press(app.buttons["Unlock"])

        XCTAssertTrue(app.staticTexts["GitHub"].waitForExistence(timeout: 30))
        snapshot(app, "7-unlocked")
    }
}
