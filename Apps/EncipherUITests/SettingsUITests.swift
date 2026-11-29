import XCTest

final class SettingsUITests: XCTestCase {
    private let newMasterPassword = "purple monkey dishwasher"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testSettingsPagesOpenInsideTheApp() {
        let app = launchFreshApp()
        createVault(in: app)
        openSettings(in: app)
        snapshot(app, "1-settings")

        let importButton = app.buttons["Import Passwords"]
        #if os(iOS)
        // The row sits half under the home indicator, where it counts as hittable but taps miss.
        app.collectionViews.firstMatch.swipeUp()
        #endif
        press(importButton)
        XCTAssertTrue(app.buttons["Choose CSV File…"].waitForExistence(timeout: 10))
        snapshot(app, "2-import-page")
        goBack(in: app)

        press(app.buttons["Change Master Password"])
        let current = app.secureTextFields["changePassword.current"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        snapshot(app, "3-change-password-page")
        #if os(iOS)
        changeMasterPassword(in: app)
        #endif
    }

    #if os(iOS)
    @MainActor
    private func changeMasterPassword(in app: XCUIApplication) {
        let fields = [
            ("changePassword.current", testMasterPassword),
            ("changePassword.new", newMasterPassword),
            ("changePassword.confirmation", newMasterPassword),
        ]
        for (identifier, text) in fields {
            let field = app.secureTextFields[identifier]
            focus(field)
            field.typeText(text)
        }
        press(app.buttons["Change"])
        XCTAssertTrue(app.buttons["Import Passwords"].waitForExistence(timeout: 30), "Didn't return to Settings after changing the password")

        lockVault(in: app)
        let unlockField = app.secureTextFields["unlock.secret"]
        press(unlockField)
        unlockField.typeText(newMasterPassword)
        press(app.buttons["Unlock"])
        XCTAssertTrue(app.buttons["New Item"].firstMatch.waitForExistence(timeout: 30), "New master password didn't unlock the vault")
    }
    #endif

    @MainActor
    private func openSettings(in app: XCUIApplication) {
        #if os(macOS)
        app.typeKey(",", modifierFlags: .command)
        #else
        showSidebar(in: app)
        press(app.buttons["Settings"].firstMatch)
        #endif
        XCTAssertTrue(app.buttons["Import Passwords"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func goBack(in app: XCUIApplication) {
        #if os(macOS)
        press(app.buttons["Back"].firstMatch)
        #else
        app.navigationBars.buttons["Settings"].tap()
        #endif
        XCTAssertTrue(app.buttons["Import Passwords"].waitForExistence(timeout: 10))
    }
}
