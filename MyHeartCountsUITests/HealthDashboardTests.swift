//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

@_spi(TestingSupport)
import GroveHealthKit
import MyHeartCountsShared
import XCTest
import XCTestExtensions
import XCTGroveQuestionnaire
import XCTHealthKit


class HealthDashboardTests: MHCTestCase, @unchecked Sendable {
    func testHealthDashboardDataEntryBMIDirect() throws {
        let value = Int.random(in: 20...50)
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        XCTAssert(app.buttons["Body Mass Index"].waitForExistence(timeout: 2))
        app.buttons["Body Mass Index"].tap()
        XCTAssert(app.navigationBars["Body Mass Index"].buttons["Add Data"].waitForExistence(timeout: 2))
        app.navigationBars["Body Mass Index"].buttons["Add Data"].tap()
        
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.question("bmi-input-mode").select("Body Mass Index")
        XCTAssert(questionnaire.question("bmi").waitUntilAsked())
        try questionnaire.question("bmi").enterNumber(Double(value))
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        
        // the server extracts the entered value into the stats documents
        XCTAssert(app.staticTexts["Most Recent Sample: \(value)"].waitForExistence(timeout: 10))
    }
    
    
    func testHealthDashboardDataEntryBMIIndirectMetric() throws {
        try launchAppAndEnrollIntoStudy(
            heightEntryUnitOverride: .cm,
            weightEntryUnitOverride: .kg
        )
        goToTab(.heartHealth)
        app.buttons["Body Mass Index"].tap()
        app.navigationBars["Body Mass Index"].buttons["Add Data"].tap()
        
        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("weight").enterNumber(67)
        try questionnaire.question("height").enterNumber(186)
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts.element(matching: "label MATCHES %@", "Most Recent Sample: 19.37").waitForExistence(timeout: 10))
    }
    
    
    func testHealthDashboardDataEntryBMIIndirectUSUnits() throws {
        try launchAppAndEnrollIntoStudy(
            heightEntryUnitOverride: .feet,
            weightEntryUnitOverride: .lbs
        )
        goToTab(.heartHealth)
        app.buttons["Body Mass Index"].tap()
        app.navigationBars["Body Mass Index"].buttons["Add Data"].tap()
        
        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("weight").enterNumber(147.7)
        // the height in feet and inches is set on two picker wheels, which appear once the height row is tapped
        let heightRow = app.buttons["MHC:HeightRow"]
        XCTAssert(heightRow.waitForExistence(timeout: 2))
        heightRow.tap()
        let feetPicker = app.pickers["FeetPicker"].pickerWheels.element
        let inchesPicker = app.pickers["InchesPicker"].pickerWheels.element
        XCTAssert(feetPicker.waitForExistence(timeout: 2))
        XCTAssert(inchesPicker.waitForExistence(timeout: 2))
        func setPicker(_ picker: XCUIElement, to value: String) {
            for _ in 0..<7 {
                picker.adjust(toPickerWheelValue: value)
                sleep(for: .seconds(0.5))
                if picker.value as? String == value {
                    return
                }
            }
        }
        setPicker(feetPicker, to: "6 ft")
        setPicker(inchesPicker, to: "1 in")
        XCTAssertEqual(heightRow.value as? String, "6‘ 1“")
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts.element(matching: "label MATCHES %@", "Most Recent Sample: 19.49").waitForExistence(timeout: 10))
    }
    
    
    func testBloodLipidsEntry() throws {
        let value = Int.random(in: 30..<400)
        
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        app.buttons["LDL Cholesterol"].tap()
        app.navigationBars["LDL Cholesterol"].buttons["Add Data"].tap()
        
        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("ldl").enterNumber(Double(value))
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts["Most Recent Sample: \(value) mg/dL"].waitForExistence(timeout: 10))
    }


    func testDeleteDashboardEntry() throws {
        let value = Int.random(in: 30..<400)

        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        app.buttons["LDL Cholesterol"].tap()
        app.navigationBars["LDL Cholesterol"].buttons["Add Data"].tap()

        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("ldl").enterNumber(Double(value))
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        let mostRecentSample = app.staticTexts["Most Recent Sample: \(value) mg/dL"]
        XCTAssert(mostRecentSample.waitForExistence(timeout: 10))

        // the detail view lists the entry, from its questionnaire response
        let entry = app.descendants(matching: .any)
            .matching(identifier: "MHC:DashboardEntry")
            .element(matching: NSPredicate(format: "label BEGINSWITH %@", "\(value) mg/dL"))
        XCTAssert(entry.waitForExistence(timeout: 5))
        if !entry.isHittable {
            app.swipeUp()
        }
        entry.swipeLeft()
        XCTAssert(app.buttons["Delete"].waitForExistence(timeout: 2))
        app.buttons["Delete"].tap()
        XCTAssert(app.buttons["Delete Entry"].waitForExistence(timeout: 2))
        app.buttons["Delete Entry"].tap()

        // the entry disappears right away; the server then removes its value from the dashboard
        XCTAssert(entry.waitForNonExistence(timeout: 5))
        XCTAssert(mostRecentSample.waitForNonExistence(timeout: 10))
    }


    func testNicotineExposureQuestionnaire() throws {
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        
        XCTAssert(app.buttons["Nicotine Exposure"].waitForExistence(timeout: 2))
        app.buttons["Nicotine Exposure"].tap()
        
        XCTAssert(app.navigationBars["Nicotine Exposure"].buttons["Add Data"].waitForExistence(timeout: 2))
        
        app.navigationBars["Nicotine Exposure"].buttons["Add Data"].tap()
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.question("dcb2277e-fe96-4f45-844a-ef58a9516380").select("Never smoked/vaped")
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts["Most Recent Response: Never Smoked"].waitForExistence(timeout: 10))

        app.navigationBars["Nicotine Exposure"].buttons["Add Data"].tap()
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.question("dcb2277e-fe96-4f45-844a-ef58a9516380").select("Quit >5 years ago")
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts["Most Recent Response: Quit more than 5 years ago"].waitForExistence(timeout: 10))
    }


    func testNicotineExposureEntryViaScoreSheet() throws {
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        // two components, so that the nicotine response is the third one, which makes the overall score appear
        try enterBMIAndLDLCholesterol()

        // entering the samples scrolled the dashboard down, which unloads the score card's list cell
        let dashboardScore = app.buttons["MHC:OverallScore"]
        for _ in 0..<4 where !dashboardScore.exists {
            app.swipeDown()
        }
        XCTAssert(dashboardScore.waitForExistence(timeout: 2))
        XCTAssert(
            app.buttons
                .element(matching: "identifier == %@ AND value BEGINSWITH %@", "MHC:OverallScore", "No Data")
                .waitForExistence(timeout: 5)
        )
        XCTAssertEqual(app.buttons["MHC:DashboardTile:Nicotine Exposure"].value as? String, "No Data")

        dashboardScore.tap()
        XCTAssert(app.navigationBars["Heart Health Score"].waitForExistence(timeout: 2))
        let sheetScore = app.descendants(matching: .any)["MHC:ScoreSheet:OverallScore"]
        XCTAssert(sheetScore.waitForExistence(timeout: 2))
        XCTAssertEqual(sheetScore.value as? String, "No Data")

        let addNicotineButton = app.buttons["MHC:ScoreSheet:AddData:Nicotine Exposure"]
        XCTAssert(addNicotineButton.waitForExistence(timeout: 2))
        addNicotineButton.tap()
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.question("dcb2277e-fe96-4f45-844a-ef58a9516380").select("Never smoked/vaped")
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())

        // the nicotine row moves from "Complete Your Score" to "Components With Data"
        XCTAssert(addNicotineButton.waitForNonExistence(timeout: 10))
        XCTAssert(app.buttons["MHC:ScoreSheet:Component:Nicotine Exposure"].waitForExistence(timeout: 2))
        // the overall score at the top of the sheet appears
        XCTAssert(
            app.descendants(matching: .any)
                .element(matching: "identifier == %@ AND value MATCHES %@", "MHC:ScoreSheet:OverallScore", "[0-9]+")
                .waitForExistence(timeout: 10)
        )
        let score = try XCTUnwrap(sheetScore.value as? String)

        app.navigationBars["Heart Health Score"].buttons["Close"].tap()
        XCTAssert(app.navigationBars["Heart Health Score"].waitForNonExistence(timeout: 2))
        // the dashboard shows the same overall score
        XCTAssert(
            app.buttons
                .element(matching: "identifier == %@ AND value MATCHES %@", "MHC:OverallScore", "\(score)([^0-9].*)?")
                .waitForExistence(timeout: 5)
        )
        // the nicotine tile shows the new response's score
        XCTAssert(
            app.buttons
                .element(matching: "identifier == %@ AND value MATCHES %@", "MHC:DashboardTile:Nicotine Exposure", "Score Result: [0-9]+ percent")
                .waitForExistence(timeout: 5)
        )
    }


    func testDietScoreProcessing() throws {
        // The survey contains multiple questions on one page and needs a dedicated UI-test flow.
        throw XCTSkip("TODO")
    }
    
    
    func testBloodPressureDataEntry() throws {
        guard !HealthKit.needsBloodPressureAuthFlowFix else {
            throw XCTSkip("Skipping bc of iOS 26.5.x Blood Pressure auth issue")
        }
            
        let systolic = Int.random(in: 100...140)
        let diastolic = Int.random(in: 60...90)
        
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        app.swipeUp()
        XCTAssert(app.buttons["Blood Pressure"].waitForExistence(timeout: 2))
        app.buttons["Blood Pressure"].tap()
        
        XCTAssert(app.navigationBars["Blood Pressure"].waitForExistence(timeout: 2))
        app.navigationBars["Blood Pressure"].buttons["Add Data"].tap()
        
        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("systolic").enterNumber(Double(systolic))
        try questionnaire.question("diastolic").enterNumber(Double(diastolic))
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        
        XCTAssert(app.staticTexts["Most Recent Sample: \(systolic) over \(diastolic)"].waitForExistence(timeout: 10))
    }
    
    
    func testQuantityInputBounds() throws {
        try launchAppAndEnrollIntoStudy()
        goToTab(.heartHealth)
        
        app.buttons["Blood Pressure"].tap()
        app.navigationBars["Blood Pressure"].buttons["Add Data"].tap()
        XCTAssert(questionnaire.waitUntilPresented())
        
        // systolic values must be within 60...250, diastolic values within 30...150
        try questionnaire.question("systolic").enterNumber(50)
        try questionnaire.question("diastolic").enterNumber(80)
        XCTAssertFalse(questionnaire.waitUntilReadiness(.ready, timeout: 2))
        try questionnaire.question("systolic").element.textFields.firstMatch.clear()
        try questionnaire.question("systolic").enterNumber(120)
        XCTAssert(questionnaire.waitUntilReadiness(.ready))
        
        try questionnaire.question("diastolic").element.textFields.firstMatch.clear()
        try questionnaire.question("diastolic").enterNumber(160)
        XCTAssertFalse(questionnaire.waitUntilReadiness(.ready, timeout: 2))
        try questionnaire.question("diastolic").element.textFields.firstMatch.clear()
        try questionnaire.question("diastolic").enterNumber(80)
        XCTAssert(questionnaire.waitUntilReadiness(.ready))
    }
    
    
    func testSleepSessionsSheet() throws {
        try launchAppAndEnrollIntoStudy(enableDebugMode: true, extraLaunchArgs: [
            "--dashboardConsiderAllSleepData"
        ])
        openAccountSheet()
        app.swipeUp()
        app.swipeUp()
        app.buttons["Debug"].tap()
        app.swipeUp()
        app.buttons["Add Sleep Sessions"].tap()
        app.handleHealthKitAuthorization()
        sleep(for: .seconds(2))
        app.navigationBars.buttons["BackButton"].tap()
        app.navigationBars.buttons["Close"].tap()
        goToTab(.heartHealth)
        app.swipeUp()
        app.buttons["Sleep"].tap()
        XCTAssert(app.staticTexts["Most Recent Night: 6 hours and 36 minutes"].waitForExistence(timeout: 5))
    }
}


extension HealthDashboardTests {
    /// Enters a BMI and an LDL cholesterol sample via the dashboard tiles, and returns to the dashboard.
    private func enterBMIAndLDLCholesterol() throws {
        XCTAssert(app.buttons["Body Mass Index"].waitForExistence(timeout: 2))
        app.buttons["Body Mass Index"].tap()
        XCTAssert(app.navigationBars["Body Mass Index"].buttons["Add Data"].waitForExistence(timeout: 2))
        app.navigationBars["Body Mass Index"].buttons["Add Data"].tap()
        XCTAssert(questionnaire.waitUntilPresented())
        questionnaire.question("bmi-input-mode").select("Body Mass Index")
        XCTAssert(questionnaire.question("bmi").waitUntilAsked())
        try questionnaire.question("bmi").enterNumber(23)
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts["Most Recent Sample: 23"].waitForExistence(timeout: 10))
        app.navigationBars["Body Mass Index"].buttons["Close"].tap()

        XCTAssert(app.buttons["LDL Cholesterol"].waitForExistence(timeout: 2))
        app.buttons["LDL Cholesterol"].tap()
        XCTAssert(app.navigationBars["LDL Cholesterol"].buttons["Add Data"].waitForExistence(timeout: 2))
        app.navigationBars["LDL Cholesterol"].buttons["Add Data"].tap()
        XCTAssert(questionnaire.waitUntilPresented())
        try questionnaire.question("ldl").enterNumber(100)
        questionnaire.submit()
        XCTAssert(questionnaire.waitUntilDismissed())
        XCTAssert(app.staticTexts["Most Recent Sample: 100 mg/dL"].waitForExistence(timeout: 10))
        app.navigationBars["LDL Cholesterol"].buttons["Close"].tap()
    }
}
