//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveLocalization
import XCTest
import XCTestExtensions
import XCTGroveQuestionnaire
import XCTHealthKit


/// Walks through the app for the App Store and README screenshots.
///
/// Run it through `fastlane screenshots`; see `fastlane/SCREENSHOTS.md`. The test only brings each scene on screen, and
/// `fastlane/capture_screenshots.rb` takes the actual picture, since XCTest can return the wrong one of the iPhone Duo's two displays.
final class MHCScreenshotting: MHCTestCase, @unchecked Sendable {
    /// The raw values need to be kept in sync with `fastlane/capture_screenshots.rb`.
    enum Scene: String {
        case home
        case dashboard
        case stats
        case survey
        case sleep
        case nudge
        case article
    }
    
    /// The iPhone Duo's displays.
    enum Display: String {
        case outer
        case inner
    }
    
    private var outputDirectory: URL! // swiftlint:disable:this implicitly_unwrapped_optional
    /// The names of the requested screenshots, e.g. `en-US/home`.
    private var requestedScreenshots: Set<String> = []
    
    func testTakeAppStoreScreenshots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["MHC_SCREENSHOT_DIRECTORY"], let screenshots = environment["MHC_SCREENSHOTS"] else {
            throw XCTSkip("Run this test through `fastlane screenshots`.")
        }
        outputDirectory = URL(filePath: directory, directoryHint: .isDirectory)
        requestedScreenshots = Set(screenshots.split(separator: ",").map(String.init))
        if let display = environment["MHC_SCREENSHOT_DISPLAY"] {
            try selectDisplay(XCTUnwrap(Display(rawValue: display)))
        }
        // The alert can appear while the test is busy with something else, e.g. with the Health permissions.
        // Without this, XCTest would dismiss it by not allowing notifications.
        addUIInterruptionMonitor(withDescription: "Notifications") { alert in
            let allowButton = alert.buttons["Allow"]
            guard allowButton.exists else {
                return false
            }
            allowButton.tap()
            return true
        }
        for locale in [Locale.enUS, .esES, .enUK] {
            try runScreenshotsFlow(for: locale)
        }
    }
    
    private func runScreenshotsFlow(for locale: Locale) throws {
        let localeKey = try XCTUnwrap(LocalizationKey(locale: locale)).description
        guard requestedScreenshots.contains(where: { $0.hasPrefix("\(localeKey)/") }) else {
            return
        }
        try launchAppAndEnrollIntoStudy(
            locale: locale,
            handlePermissionPrompts: .no, // see waitForHomeTab()
            // the "go to home tab" thing implies checking for the on-screen existence of certain texts, which will fail if the language isn't english.
            // we instead manually go to the home tab.
            skipGoingToHomeTab: true,
            extraLaunchArgs: [
                "--dashboardConsiderAllSleepData"
            ],
            extraEnvironmentEntries: [
                "MHC_IS_TAKING_DEMO_SCREENSHOTS": "1"
            ]
        )
        waitForHomeTab()
        selectTab(.home)
        // also completes the article's task, which the home tab then shows as completed.
        try captureArticle()
        try capture(.home)
        try captureDashboard()
        try captureSleep()
        try captureStats()
        try captureNudge()
        try captureSurvey() // last, since the buttons for closing it can only be found in English
    }
}


// MARK: Scenes

extension MHCScreenshotting {
    /// Waits until the app has set up its test environment, including the demo data, and allows everything it asks for in the meantime.
    ///
    /// On a new simulator, the prompts can take a while to appear, and can come at the same time.
    private func waitForHomeTab() {
        let notificationsAlert = XCUIApplication.springboard.alerts.element(matching: "label CONTAINS 'Would Like to Send You Notifications'")
        let healthSheet = app.navigationBars["Health Access"]
        let isReady = waitUntil(timeout: 300) {
            if notificationsAlert.exists {
                notificationsAlert.buttons["Allow"].tap()
                return false
            } else if healthSheet.exists {
                app.handleHealthKitAuthorization()
                return false
            } else {
                return tabButton(.home).exists
            }
        }
        XCTAssert(isReady, "The app didn't finish setting up its test environment")
    }
    
    // The iPhone Duo places the tabs and the toolbar buttons next to the screen's content, instead of in a tab bar and a navigation bar.
    // The functions below therefore look for them in the entire app.
    
    private func tabButton(_ tab: RootLevelTab) -> XCUIElement {
        app.buttons["MHC:Tab:\(tab.rawValue)"].firstMatch
    }
    
    private func selectTab(_ tab: RootLevelTab) {
        let button = tabButton(tab)
        XCTAssert(button.wait(for: \.isHittable, toEqual: true, timeout: 10))
        button.tap()
        sleep(for: .seconds(0.5))
    }
    
    private func tapToolbarButton(_ identifier: String) {
        let button = app.buttons[identifier].firstMatch
        XCTAssert(button.wait(for: \.isHittable, toEqual: true, timeout: 10))
        button.tap()
    }
    
    /// Taps a button in a list, after scrolling down to it.
    private func scrollToAndTap(_ button: XCUIElement) {
        for _ in 0..<10 where !(button.exists && button.isHittable) {
            app.swipeUp()
        }
        button.tap()
    }
    
    private func openDebugOptions() {
        tapToolbarButton("MHC:YourAccount")
        scrollToAndTap(app.buttons["Debug"])
    }
    
    /// Closes the debug options and the account sheet, by position, since the close button's label depends on the language.
    private func closeAccountSheetAndDebugOptions() {
        let sheet = app.otherElements["MHC:AccountSheet"].firstMatch
        // Usually takes two taps: back, and then close. Locking the device can also take the sheet back to its first page.
        for _ in 0..<3 where sheet.exists {
            sheet.navigationBars.buttons.firstMatch.tap()
            sleep(for: .seconds(1))
        }
        XCTAssertFalse(sheet.exists)
    }
    
    private func captureArticle() throws {
        // open the "Welcome to My Heart Counts" article
        // works when only looking at the prefix, bc there is only a single article on the Home tab.
        app.buttons.matching("identifier BEGINSWITH %@", "Read Article: ").element.tap()
        XCTAssert(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10))
        try capture(.article)
        tapToolbarButton("Close")
    }
    
    /// Opens the Heart Health tab, and waits until every score that is on screen has been computed from the demo data.
    private func openDashboard() throws {
        selectTab(.heartHealth)
        XCTAssert(app.buttons["MHC:DashboardTile:Sleep"].waitForExistence(timeout: 10))
        let missingScores = app.descendants(matching: .any).matching("label CONTAINS %@", try lookupLocalizedString("Tap to learn more…"))
        XCTAssert(waitUntil(timeout: 120) { !missingScores.firstMatch.exists }, "The dashboard is still missing scores")
    }
    
    private func captureDashboard() throws {
        guard isRequested(.dashboard) else {
            return
        }
        try openDashboard()
        try capture(.dashboard)
    }
    
    private func captureStats() throws {
        guard isRequested(.stats) else {
            return
        }
        selectTab(.stats)
        XCTAssert(app.buttons["MHC:EngagementTile:Tasks"].waitForExistence(timeout: 10))
        sleep(for: .seconds(3)) // the number of walk tests is loaded from Firestore
        try capture(.stats)
    }
    
    private func captureSleep() throws {
        guard isRequested(.sleep) else {
            return
        }
        try openDashboard()
        app.buttons["MHC:DashboardTile:Sleep"].tap()
        XCTAssert(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10))
        try capture(.sleep)
        tapToolbarButton("Close")
    }
    
    private func captureSurvey() throws {
        guard isRequested(.survey) else {
            return
        }
        selectTab(.home)
        // open the diet questionnaire
        // note: we make use of the fact here that the english and spanish titles have the same prefix "Diet" vs "Dieta".
        scrollToAndTap(app.buttons.matching("identifier BEGINSWITH %@", "Answer Survey: Diet").element)
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.tapPrimaryAction() // the first page only has an introduction
        // using the identifiers, since the labels depend on the language
        for (question, answer) in [("92a6518b-61dd-442c-8082-09c3457daada", "true"), ("bbf31b7d-ea50-45bf-88a9-5c5c21466ce8", "false")] {
            let option = questionnaire.question(question).element.buttons["Choice:\(answer)"]
            XCTAssert(option.waitForExistence(timeout: 10))
            option.tap()
            sleep(for: .seconds(1)) // answering a question scrolls to the next one
        }
        app.swipeDown()
        try capture(.survey)
    }
    
    /// Sends a nudge notification and captures it on the lock screen.
    private func captureNudge() throws {
        guard isRequested(.nudge) else {
            return
        }
        openDebugOptions()
        scrollToAndTap(app.buttons["Send Demo Nudge Notification"])
        
        // lock the device
        XCUIDevice.shared.pressLockButton()
        // turn on the device (doesn't unlock)
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication.springboard
        let notification = springboard.descendants(matching: .any)["NotificationShortLookView"]
        XCTAssert(notification.waitForExistence(timeout: 60))
        try capture(.nudge)
        // dismiss the notification, so that the next screenshot (for the next language) only contains that
        notification.swipeLeft()
        let clearButton = springboard.buttons.matching("identifier = %@ && label = %@", "swipe-action-button-identifier", "Clear").element
        XCTAssert(clearButton.waitForExistence(timeout: 10))
        clearButton.tap()
        app.activate() // also unlocks the device
        closeAccountSheetAndDebugOptions()
    }
}


// MARK: Capturing

extension MHCScreenshotting {
    private func screenshotName(for scene: Scene) throws -> String {
        "\(try XCTUnwrap(LocalizationKey(locale: appLocale)).description)/\(scene.rawValue)"
    }
    
    private func isRequested(_ scene: Scene) -> Bool {
        (try? screenshotName(for: scene)).map(requestedScreenshots.contains) ?? false
    }
    
    /// Asks `capture_screenshots.rb` for a picture of what is currently on screen, by creating a `.ready` file, and waits for it to take it.
    ///
    /// Does nothing if the scene wasn't requested.
    private func capture(_ scene: Scene) throws {
        guard isRequested(scene) else {
            return
        }
        sleep(for: .seconds(1)) // give it some time to complete whatever animation might currently still be going on.
        let url = outputDirectory.appending(path: try screenshotName(for: scene), directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathExtension("ready"))
        let didCapture = waitUntil(timeout: 60) {
            FileManager.default.fileExists(atPath: url.appendingPathExtension("png").path)
        }
        XCTAssert(didCapture, "Nothing captured \(url.lastPathComponent)")
    }
    
    /// Opens or closes the iPhone Duo, so that it uses the display.
    private func selectDisplay(_ display: Display) throws {
        #if compiler(>=6.4.4) // Xcode 27.3
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "Only an iPhone Duo has more than one display.")
        hinge.angle = switch display {
        case .outer: 0
        case .inner: .pi
        }
        sleep(for: .seconds(3)) // give it some time to switch displays
        XCUIDevice.shared.press(.home)
        #else
        XCTFail("Setting the iPhone Duo's hinge angle requires Xcode 27.3")
        #endif
    }
}


extension MHCTestCase {
    /// Looks up the localized string `key` in the main app's localization catalogue, for app's current language.
    ///
    /// If no entry exists for the key, the key itself is returned.
    func lookupLocalizedString(_ key: String) throws -> String {
        try XCTUnwrap(app.mainBundle).localizedString(forKey: key, tables: [.default], localizations: [appLocale.language]) ?? key
    }
}
