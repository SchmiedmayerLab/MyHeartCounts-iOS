//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import MyHeartCountsShared
import XCTest


final class RegressionTests: MHCTestCase, @unchecked Sendable {
    func testFB22483867() throws {
        try launchAppAndEnrollIntoStudy()
        openAccountSheet()
        XCTAssert(app.staticTexts["Sign-In & Security"].waitForExistence(timeout: 5))
        app.staticTexts["Sign-In & Security"].tap()
        XCTAssert(app.buttons["Change Password"].waitForExistence(timeout: 2))
        XCUIDevice.shared.press(.home)
        sleep(for: .seconds(3))
        app.activate()
        XCTAssert(app.buttons["Change Password"].waitForExistence(timeout: 2))
    }


    /// The app gets killed while it is logging out, and is then launched again.
    ///
    /// The logout cleanup removes the enrollment, including the saved Firebase config, right away,
    /// but only marks the onboarding as incomplete two seconds later.
    /// A kill in between used to leave the app with a completed onboarding but nothing to load the account for,
    /// i.e., with an empty screen (black in Dark Mode) on every later launch.
    func testRelaunchAfterInterruptedLogoutShowsOnboarding() throws {
        try launchAppAndEnrollIntoStudy()
        logOutAndTerminateWhileLoggingOut()
        try relaunchWithoutTestEnvironment()
        XCTAssert(onboardingWelcome.waitForExistence(timeout: 20))
    }


    /// Reproduces the empty screen described in ``testRelaunchAfterInterruptedLogoutShowsOnboarding()``, with the fix disabled,
    /// and then checks that a device stuck in it recovers once the fix is active (i.e., after updating the app).
    func testInterruptedLogoutLeavesEmptyScreenWithoutFix() throws {
        try launchAppAndEnrollIntoStudy()
        logOutAndTerminateWhileLoggingOut()
        // If the kill came before the logout cleanup removed the enrollment, the first relaunch still restores it,
        // finds no signed-in user, and runs the cleanup again, which also doesn't reset the onboarding.
        // The second relaunch shows the empty screen either way.
        try relaunchWithoutTestEnvironment(disableFix: true)
        try relaunchWithoutTestEnvironment(disableFix: true)
        // give the app time to show something, if it is going to
        XCTAssertFalse(onboardingWelcome.waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.element.exists)
        XCTAssertEqual(app.staticTexts.count, 0, "Expected an empty screen")
        try relaunchWithoutTestEnvironment()
        XCTAssert(onboardingWelcome.waitForExistence(timeout: 20))
    }
}


extension RegressionTests {
    /// Disables the app's fix for the empty screen, see `FeatureFlags.disableOnboardingResetWithoutEnrollment`.
    private static let disableFixLaunchArg = "--disableOnboardingResetWithoutEnrollment"

    private var onboardingWelcome: XCUIElement {
        app.staticTexts.element(matching: "label MATCHES %@", "Welcome to the My Heart Counts(\\n| )Cardiovascular Health Study")
    }

    /// Logs out via the account sheet, and kills the app while it is still logging out.
    private func logOutAndTerminateWhileLoggingOut() {
        openAccountSheet()
        app.swipeUp()
        app.buttons["Log Out"].tap()
        app.alerts["Log Out"].buttons["Log Out"].tap()
        // "Logging Out…" is shown from the start of the logout cleanup until the onboarding gets reset,
        // two seconds after the cleanup is done. Firebase has already signed the user out by then.
        let loggingOut = app.descendants(matching: .any).matching("label == %@", "Logging Out…").firstMatch
        XCTAssert(loggingOut.waitForExistence(timeout: 20))
        app.terminate()
    }

    /// Launches the app again, keeping its data, without setting up a test environment.
    private func relaunchWithoutTestEnvironment(disableFix: Bool = false) throws {
        try launchAppAndEnrollIntoStudy(
            testEnvironmentConfig: .disabled,
            handlePermissionPrompts: .no,
            skipGoingToHomeTab: true,
            extraLaunchArgs: [disableFix ? Self.disableFixLaunchArg : nil]
        )
    }
}
