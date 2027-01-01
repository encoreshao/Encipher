import XCTest

let testMasterPassword = "correct horse battery"

extension XCTestCase {
    @MainActor
    func launchFreshApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetVaultForUITests"]
        app.launch()
        return app
    }

    @MainActor
    func createVault(in app: XCUIApplication, snapshots: Bool = false) {
        let masterPassword = app.secureTextFields["createVault.password"]
        XCTAssertTrue(masterPassword.waitForExistence(timeout: 10))
        press(masterPassword)
        masterPassword.typeText(testMasterPassword)
        let confirmation = app.secureTextFields["createVault.confirmation"]
        press(confirmation)
        confirmation.typeText(testMasterPassword)
        if snapshots { snapshot(app, "1-create-vault") }
        press(app.buttons["Create Vault"])

        XCTAssertTrue(app.staticTexts["Your Recovery Key"].waitForExistence(timeout: 30))
        if snapshots { snapshot(app, "2-recovery-key") }
        #if os(macOS)
        app.checkBoxes.firstMatch.click()
        #else
        // Tapping the switch's centre lands on its label, which doesn't toggle it.
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        #endif
        press(app.buttons["Continue"])
        XCTAssertTrue(app.buttons["New Item"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// Pops pushed pages until the home grid is showing.
    @MainActor
    func showList(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Encipher", "Settings", "Password Health", "Back"])).firstMatch
        for _ in 0..<4 where back.waitForExistence(timeout: 2) {
            press(back)
        }
    }

    @MainActor
    func showSidebar(in app: XCUIApplication) {
        showList(in: app)
    }

    /// Folder chips are buttons labelled with their name and item count.
    @MainActor
    func chip(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    @MainActor
    func lockVault(in app: XCUIApplication) {
        showSidebar(in: app)
        press(app.buttons["Lock"].firstMatch)
        XCTAssertTrue(app.secureTextFields["unlock.secret"].waitForExistence(timeout: 10))
    }

    /// Clears a field by deleting characters rather than select-all, which iOS text fields lack.
    @MainActor
    func replaceText(in element: XCUIElement, with text: String, currentLength: Int) {
        #if os(macOS)
        element.click()
        element.typeKey("a", modifierFlags: .command)
        element.typeText(XCUIKeyboardKey.delete.rawValue)
        #else
        focus(element)
        element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentLength + 2))
        #endif
        if !text.isEmpty {
            element.typeText(text)
        }
    }

    /// A tap that lands while a form is still scrolling doesn't focus the field, so retry.
    @MainActor
    func focus(_ element: XCUIElement) {
        for _ in 0..<3 {
            press(element)
            let focused = NSPredicate(format: "hasKeyboardFocus == true")
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: element)], timeout: 2) == .completed {
                return
            }
        }
        XCTFail("Couldn't focus \(element)")
    }

    @MainActor
    func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
