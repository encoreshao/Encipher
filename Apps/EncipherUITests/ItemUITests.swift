import XCTest

final class ItemUITests: XCTestCase {
    private let originalPassword = "hunter2-Secret"
    private let changedPassword = "n3w-Secret-42"
    private let totpSecret = "JBSWY3DPEHPK3PXP"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testDetailEditAndDelete() throws {
        #if os(macOS)
        throw XCTSkip("macOS XCUITest needs ~15 s per step here and its accessibility tree lags SwiftUI updates; covered on iOS.")
        #endif
        let app = launchFreshApp()
        createVault(in: app)
        addLogin(in: app)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10), "Saving should open the new item")
        checkDetail(in: app)

        checkPasswordHealth(in: app)
        rejectInvalidOneTimeCode(in: app)
        changeTitlePasswordAndRemoveOneTimeCode(in: app)
        cancelDiscardsChanges(in: app)
        useGeneratedPassword(in: app)
        moveIntoNewFolder(in: app)
        delete(in: app)
    }

    @MainActor
    private func addLogin(in app: XCUIApplication) {
        press(app.buttons["New Item"].firstMatch)
        let title = app.textFields["item.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        press(title)
        title.typeText("GitHub")
        let username = app.textFields["item.username"]
        press(username)
        username.typeText("octocat")
        let password = app.secureTextFields["item.password"]
        press(password)
        password.typeText(originalPassword)
        let site = app.textFields["item.website.0"]
        press(site)
        site.typeText("github.com")
        let totp = app.textFields["item.totp"]
        press(totp)
        totp.typeText(totpSecret)
        let notes = app.textViews["item.notes"]
        // Return moves to the next field, which also scrolls Notes into view above the keyboard.
        totp.typeText("\n")
        notes.typeText("Backup codes are in the safe")
        snapshot(app, "1-new-login-filled")
        saveAndWaitForEditorToClose(in: app)
    }

    @MainActor
    private func checkPasswordHealth(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["This password is easy to guess."].waitForExistence(timeout: 10))
        snapshot(app, "health-item-warning")
        app.navigationBars.buttons.firstMatch.tap()
        press(app.buttons["vault.switcher"])
        press(app.buttons["Password Health"])
        XCTAssertTrue(app.staticTexts["Weak passwords"].waitForExistence(timeout: 5))
        snapshot(app, "health-page")
        press(app.buttons.containing(.staticText, identifier: "GitHub").firstMatch)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func checkDetail(in app: XCUIApplication) {
        XCTAssertTrue(text("octocat", in: app).exists)
        XCTAssertTrue(text("github.com", in: app).exists)
        XCTAssertTrue(text("Backup codes are in the safe", in: app).exists)

        XCTAssertFalse(text(originalPassword, in: app).exists, "Password is shown before reveal")
        let code = app.staticTexts["totp.code"]
        XCTAssertTrue(code.exists)
        let codeText = code.label.isEmpty ? (code.value as? String ?? "") : code.label
        XCTAssertNotNil(codeText.range(of: #"\d{3} \d{3}$"#, options: .regularExpression), "Unexpected code \(codeText)")
        XCTAssertTrue(rowButton("Copy", row: "Username", in: app).exists)
        XCTAssertTrue(rowButton("Copy", row: "Password", in: app).exists)
        XCTAssertTrue(rowButton("Copy", row: "One-Time Code", in: app).exists)
        snapshot(app, "2-detail-masked")

        press(rowButton("Reveal", row: "Password", in: app))
        XCTAssertTrue(text(originalPassword, in: app).waitForExistence(timeout: 5))
        snapshot(app, "3-detail-revealed")
        press(rowButton("Hide", row: "Password", in: app))
        XCTAssertFalse(text(originalPassword, in: app).waitForExistence(timeout: 2))
    }

    @MainActor
    private func rejectInvalidOneTimeCode(in app: XCUIApplication) {
        press(app.buttons["Edit"])
        let totp = app.textFields["item.totp"]
        XCTAssertTrue(totp.waitForExistence(timeout: 5))
        replaceText(in: totp, with: "not a key!", currentLength: totpSecret.count)
        press(app.buttons["Save"])
        XCTAssertTrue(text("That one-time code setup key isn't valid.", in: app).waitForExistence(timeout: 5))
        snapshot(app, "4-edit-invalid-code")
    }

    @MainActor
    private func changeTitlePasswordAndRemoveOneTimeCode(in app: XCUIApplication) {
        replaceText(in: app.textFields["item.totp"], with: "", currentLength: "not a key!".count)
        replaceText(in: app.textFields["item.title"], with: "GitHub Work", currentLength: "GitHub".count)
        replaceText(in: app.secureTextFields["item.password"], with: changedPassword, currentLength: originalPassword.count)
        saveAndWaitForEditorToClose(in: app)

        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["GitHub Work"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["totp.code"].waitForNonExistence(timeout: 10), "One-time code still shown after removing it")
        XCTAssertTrue(historyHeader(in: app).waitForExistence(timeout: 10))
        press(rowButton("Reveal", row: "Password", in: app))
        XCTAssertTrue(text(changedPassword, in: app).waitForExistence(timeout: 5))
        snapshot(app, "5-detail-after-edit")
        press(rowButton("Hide", row: "Password", in: app))
    }

    @MainActor
    private func cancelDiscardsChanges(in app: XCUIApplication) {
        press(app.buttons["Edit"])
        let title = app.textFields["item.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        replaceText(in: title, with: "Discarded", currentLength: "GitHub Work".count)
        press(app.buttons["Cancel"])
        XCTAssertTrue(app.textFields["item.title"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["GitHub Work"].firstMatch.exists)
        XCTAssertFalse(text("Discarded", in: app).exists)
    }

    @MainActor
    private func useGeneratedPassword(in app: XCUIApplication) {
        press(app.buttons["Edit"])
        XCTAssertTrue(app.buttons["Generate Password"].waitForExistence(timeout: 5))
        press(app.buttons["Generate Password"])
        XCTAssertTrue(app.textFields["item.password"].waitForExistence(timeout: 5), "Generated password should be shown")
        snapshot(app, "6-generated-password")
        saveAndWaitForEditorToClose(in: app)

        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        press(rowButton("Reveal", row: "Password", in: app))
        XCTAssertFalse(text(changedPassword, in: app).waitForExistence(timeout: 2), "Generated password wasn't applied")
        press(rowButton("Hide", row: "Password", in: app))
    }

    @MainActor
    private func moveIntoNewFolder(in app: XCUIApplication) {
        showSidebar(in: app)
        press(app.buttons["New Folder"].firstMatch)
        let name = app.textFields["folder.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        replaceText(in: name, with: "Work\n", currentLength: "New Folder".count)
        XCTAssertTrue(chip("Work", in: app).waitForExistence(timeout: 5), "New folder wasn't created")

        press(chip("All", in: app))
        press(app.staticTexts["GitHub Work"].firstMatch)
        press(app.buttons["More"].firstMatch)
        press(app.buttons["Move to Folder"].firstMatch)
        press(app.buttons["Work"].firstMatch)

        showSidebar(in: app)
        press(chip("Work", in: app))
        let moved = app.staticTexts["GitHub Work"].firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 5), "Item isn't in the folder")
        snapshot(app, "7-folder")
        press(moved)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func delete(in app: XCUIApplication) {
        press(app.buttons["More"].firstMatch)
        press(app.buttons["Delete…"].firstMatch)
        let confirm = app.sheets.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snapshot(app, "8-confirm-delete")
        press(confirm)

        XCTAssertTrue(text("No Items", in: app).waitForExistence(timeout: 10), "List doesn't return to empty after deleting")
        XCTAssertFalse(text("GitHub Work", in: app).exists)
        snapshot(app, "9-after-delete")
    }

    @MainActor
    private func saveAndWaitForEditorToClose(in app: XCUIApplication) {
        press(app.buttons["Save"])
        XCTAssertTrue(app.textFields["item.title"].waitForNonExistence(timeout: 15), "Editor didn't close after saving")
    }

    /// Rows built with LabeledContent prefix their label onto each child ("Username, octocat"),
    /// so match the visible text at the end of the accessibility label or value.
    @MainActor
    private func text(_ value: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(
            format: "label == %@ OR label ENDSWITH %@ OR value == %@", value, ", " + value, value
        )).firstMatch
    }

    @MainActor
    private func historyHeader(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(
            format: "label ==[c] %@ OR value ==[c] %@", "Password History", "Password History"
        )).firstMatch
    }

    @MainActor
    private func rowButton(_ action: String, row: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "label == %@ OR label == %@", "\(row), \(action)", action
        )).firstMatch
    }
}
