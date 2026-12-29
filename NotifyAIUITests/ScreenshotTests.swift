//
//  ScreenshotTests.swift
//  NotifyAIUITests
//

import XCTest

/// App Store screenshots with English sample notes. Skipped in the normal test run; started by
/// `scripts/screenshots.sh`, which sets `TEST_RUNNER_NOTIFYAI_SCREENSHOTS=1` and exports the
/// attachments as PNG files. On iOS they show the whole screen, on the Mac the app's window,
/// which the script places on a background of the size the App Store asks for.
final class ScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NOTIFYAI_SCREENSHOTS"] == "1", "Only for scripts/screenshots.sh")
        continueAfterFailure = false
    }

    /// The iPad and the Mac show list and note side by side.
    @MainActor
    private var showsListAndNote: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-screenshot-sample-data", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #if os(macOS)
        // A window of an earlier run must not decide the size.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        #endif
        app.launch()
        XCTAssertTrue(row("Q4 Product Roadmap", in: app).waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        #if os(iOS)
        element.tap()
        #else
        element.click()
        #endif
    }

    /// An element whose label starts with `text`; note rows combine title and subtitle, and
    /// selectable texts are text views with a value on the Mac.
    @MainActor
    private func row(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", text, text)).firstMatch
    }

    /// Saves the screen (iOS, status bar included) or the window (Mac) as an attachment named
    /// after the device.
    @MainActor
    private func capture(_ name: String, in app: XCUIApplication) {
        // Let animations and the keyboard settle.
        Thread.sleep(forTimeInterval: 1.5)
        #if os(iOS)
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let screenshot = XCUIScreen.main.screenshot()
        #else
        let device = "Mac"
        let screenshot = app.windows.firstMatch.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: screenshot, quality: .original)
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func openRoadmap(in app: XCUIApplication) {
        tap(row("Q4 Product Roadmap", in: app))
        XCTAssertTrue(row("The team agreed on the Q4 roadmap", in: app).waitForExistence(timeout: 10))
    }

    @MainActor
    func test1Library() {
        let app = launch()
        if showsListAndNote {
            // A different note than the summary shot.
            tap(row("Machine Learning – Lecture 5", in: app))
            XCTAssertTrue(row("Gradient descent, learning-rate schedules", in: app).waitForExistence(timeout: 10))
        }
        capture("1-Library", in: app)
    }

    @MainActor
    func test2Summary() {
        let app = launch()
        openRoadmap(in: app)
        capture("2-Summary", in: app)
    }

    @MainActor
    func test3Transcript() {
        let app = launch()
        openRoadmap(in: app)
        #if os(iOS)
        tap(app.buttons["Transcript"].firstMatch)
        #else
        // The segmented picker is a group of radio buttons on the Mac.
        tap(app.radioButtons["Transcript"].firstMatch)
        #endif
        XCTAssertTrue(row("Okay, let's get started", in: app).waitForExistence(timeout: 10))
        capture("3-Transcript", in: app)
    }

    @MainActor
    func test4Recording() {
        let app = launch()
        #if os(macOS)
        openRoadmap(in: app)
        #endif
        // Toolbars report the button's title, some versions of iOS its accessibility label.
        tap(app.buttons.matching(NSPredicate(format: "label IN {'Recording', 'Start Recording'}")).firstMatch)
        XCTAssertTrue(app.buttons["Start Recording"].firstMatch.waitForExistence(timeout: 10))
        capture("4-Recording", in: app)
    }
}
