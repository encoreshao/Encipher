import XCTest

final class VaultUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateVaultAndSwitchBetweenVaults() throws {
        #if os(macOS)
        throw XCTSkip("Covered on iOS; macOS XCUITest is too slow here.")
        #endif
        let app = launchFreshApp()
        createVault(in: app)

        openSwitcher(in: app)
        XCTAssertTrue(app.buttons["New Vault…"].firstMatch.waitForExistence(timeout: 5))
        snapshot(app, "0-vault-menu")
        press(app.buttons["New Vault…"].firstMatch)
        let name = app.textFields["vault.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        focus(name)
        name.typeText("Work")
        snapshot(app, "1-new-vault")
        press(app.buttons["Create"].firstMatch)
        XCTAssertTrue(app.buttons["Vault: Work"].waitForExistence(timeout: 10), "Didn't switch to the new vault")

        press(app.buttons["New Item"].firstMatch)
        let title = app.textFields["item.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        focus(title)
        title.typeText("Team Wiki")
        press(app.buttons["Save"])
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        showList(in: app)
        XCTAssertTrue(app.staticTexts["Team Wiki"].firstMatch.waitForExistence(timeout: 10))
        snapshot(app, "2-work-vault")

        openSwitcher(in: app)
        XCTAssertTrue(app.buttons["Personal"].firstMatch.waitForExistence(timeout: 5))
        snapshot(app, "2b-vault-menu-two-vaults")
        press(app.buttons["Personal"].firstMatch)
        XCTAssertTrue(app.staticTexts["No Items"].waitForExistence(timeout: 10), "Personal shouldn't show Work's items")
        XCTAssertFalse(app.staticTexts["Team Wiki"].exists)
        snapshot(app, "3-personal-vault")

        openSwitcher(in: app)
        press(app.buttons["Work"].firstMatch)
        XCTAssertTrue(app.staticTexts["Team Wiki"].firstMatch.waitForExistence(timeout: 10))

        lockVault(in: app)
        let unlock = app.secureTextFields["unlock.secret"]
        press(unlock)
        unlock.typeText(testMasterPassword)
        press(app.buttons["Unlock"])
        XCTAssertTrue(app.staticTexts["Team Wiki"].firstMatch.waitForExistence(timeout: 30), "The other vault didn't open with the main one")
    }

    @MainActor
    private func openSwitcher(in app: XCUIApplication) {
        let switcher = app.buttons["vault.switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 10))
        press(switcher)
    }
}
