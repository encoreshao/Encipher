import XCTest

/// Captures the launch site's screenshots from a demo vault. Run with
/// `TEST_RUNNER_MARKETING_SCREENSHOTS=1 xcodebuild test -only-testing:EncipherUITests/MarketingScreenshots`.
final class MarketingScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MARKETING_SCREENSHOTS"] != nil, "Only for the launch site")
        continueAfterFailure = false
    }

    @MainActor
    func testLight() { capture(appearance: "Light") }

    @MainActor
    func testDark() { capture(appearance: "Dark") }

    @MainActor
    private func capture(appearance: String) {
        let suffix = appearance.lowercased()
        let app = XCUIApplication()
        app.launchArguments = ["-resetVaultForUITests", "-demoVault", "-appearance", appearance]
        app.launch()
        createVault(in: app)

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) { press(notNow) }

        let search = app.textFields["vault.search"]
        press(search)
        search.typeText("Harbor")
        // The list's rows aren't in the accessibility tree yet, so click the first one by position.
        app.outlines.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 30)).click()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 15))
        replaceText(in: search, with: "", currentLength: 6)
        sleep(1)
        snapshot(app, "vault-\(suffix)")

        #if os(macOS)
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["General"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        attach(settings.screenshot(), "settings-\(suffix)")
        settings.typeKey("w", modifierFlags: .command)

        app.typeKey("\\", modifierFlags: [.option, .command])
        let quickSearch = app.textFields["Search logins"]
        if quickSearch.waitForExistence(timeout: 5) {
            quickSearch.typeText("o")
            sleep(1)
            attach(XCUIScreen.main.screenshot(), "quick-access-\(suffix)")
        }
        #endif
    }

    private func attach(_ screenshot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
