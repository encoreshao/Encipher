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

        openSection("Import & Backup", in: app)
        press(app.buttons["Import Passwords"])
        XCTAssertTrue(app.buttons["Choose CSV File…"].waitForExistence(timeout: 10))
        snapshot(app, "2-import-page")
        goBack(to: "Import & Backup", in: app)
        snapshot(app, "3-import-and-backup")
        #if os(iOS)
        goBack(to: "Settings", in: app)
        #endif

        openSection("Version", in: app)
        XCTAssertTrue(app.buttons["Check Now"].waitForExistence(timeout: 10))
        snapshot(app, "3b-version")
        #if os(iOS)
        goBack(to: "Settings", in: app)
        #endif

        openSection("Security", in: app)
        press(app.buttons["Change Master Password"])
        let current = app.secureTextFields["changePassword.current"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        snapshot(app, "4-change-password-page")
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
        XCTAssertTrue(app.buttons["Rotate Vault Key"].waitForExistence(timeout: 30), "Didn't return to Security after changing the password")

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
        XCTAssertTrue(app.buttons["Security"].firstMatch.waitForExistence(timeout: 10))
    }

    /// iPhone: a row in the Settings list. Mac: a tab in the Settings window.
    @MainActor
    private func openSection(_ name: String, in app: XCUIApplication) {
        press(app.buttons[name].firstMatch)
    }

    @MainActor
    private func goBack(to page: String, in app: XCUIApplication) {
        #if os(macOS)
        press(app.buttons["Back"].firstMatch)
        #else
        app.navigationBars.buttons[page].tap()
        #endif
        XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 10))
    }
}
