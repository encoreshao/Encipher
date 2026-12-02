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
        press(vaultInMenu("Personal", in: app))
        XCTAssertTrue(app.staticTexts["No Items"].waitForExistence(timeout: 10), "Personal shouldn't show Work's items")
        XCTAssertFalse(app.staticTexts["Team Wiki"].exists)
        snapshot(app, "3-personal-vault")

        openSwitcher(in: app)
        press(vaultInMenu("Work", in: app))
        XCTAssertTrue(app.staticTexts["Team Wiki"].firstMatch.waitForExistence(timeout: 10))

        lockVault(in: app)
        let unlock = app.secureTextFields["unlock.secret"]
        press(unlock)
        unlock.typeText(testMasterPassword)
        press(app.buttons["Unlock"])
        XCTAssertTrue(app.staticTexts["Team Wiki"].firstMatch.waitForExistence(timeout: 30), "The other vault didn't open with the main one")
    }

    @MainActor
    func testSwipeRightOpensVaultDrawer() throws {
        #if os(macOS)
        throw XCTSkip("The drawer is iPhone-only; the Mac has the vault rail.")
        #endif
        let app = launchFreshApp()
        createVault(in: app)
        XCTAssertTrue(app.buttons["vault.switcher"].waitForExistence(timeout: 10))
        snapshot(app, "drawer-closed")

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6)))
        XCTAssertTrue(app.staticTexts["Vaults"].waitForExistence(timeout: 5), "Swiping right didn't open the vault drawer")
        XCTAssertTrue(app.buttons["New Vault…"].firstMatch.exists)
        snapshot(app, "drawer-open")

        press(app.buttons["New Vault…"].firstMatch)
        XCTAssertTrue(app.textFields["vault.name"].waitForExistence(timeout: 5), "New Vault in the drawer didn't open the editor")
    }

    /// On iPad the vault rail shows the same names, so prefer the one in the open menu.
    @MainActor
    private func vaultInMenu(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let inMenu = app.popovers.buttons[name]
        return inMenu.exists ? inMenu : app.buttons[name].firstMatch
    }

    @MainActor
    private func openSwitcher(in app: XCUIApplication) {
        let switcher = app.buttons["vault.switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 10))
        press(switcher)
    }
}
