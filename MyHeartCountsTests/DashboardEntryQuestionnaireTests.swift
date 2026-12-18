//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveHealthKit
import GroveQuestionnaireFHIR
import HealthKit
import ModelsR4
@testable import MyHeartCounts
import Testing


@Suite
struct DashboardEntryQuestionnaireTests {
    // computed, as stored closures aren't concurrency-safe
    private static var writeAccesses: [([HKSampleType]) -> HealthWriteAccess] {
        [
            { _ in .allowed },
            { _ in .denied },
            { _ in .notAskedYet },
            // the BMI questionnaire's split case: MHC may save a directly entered BMI, but not weight and height
            { $0 == [SampleType.bodyMassIndex.hkSampleType] ? .allowed : .denied }
        ]
    }

    /// Every questionnaire the dashboard can present exports to FHIR, which uploading its responses requires
    /// (e.g., every choice option needs a code system).
    @Test(arguments: DashboardEntryQuestionnaire.Kind.allCases)
    func exportsToFHIR(_ kind: DashboardEntryQuestionnaire.Kind) throws {
        for writeAccess in Self.writeAccesses {
            // in feet and inches, the height is a question of MHC's own kind
            for heightUnit in [HKUnit.meterUnit(with: .centi), .foot()] {
                let entry = DashboardEntryQuestionnaire(kind, writeAccess: writeAccess, heightUnit: heightUnit)
                let exported = try ModelsR4.Questionnaire(entry.questionnaire)
                #expect(exported.url?.value?.url == kind.url)
            }
        }
    }

    /// Whole feet stay whole feet, although converting them to feet can come out just below (48 in is 3.999… ft).
    @Test(arguments: [
        (48.0, 4, 0.0),
        (73.0, 6, 1.0),
        (84.0, 7, 0.0),
        // rounds to the nearest inch, which can make a whole foot
        (71.6, 6, 0.0)
    ])
    func feetAndInches(ofHeightInInches height: Double, feet: Int, inches: Double) {
        let values = HKQuantity(unit: .inch(), doubleValue: height).valuesForFeetAndInches()
        #expect(values.feet == feet)
        #expect(values.inches == inches)
    }

    @Test
    func feetAndInchesOfHeightInCentimeters() {
        let values = HKQuantity(unit: .meterUnit(with: .centi), doubleValue: 121.92).valuesForFeetAndInches()
        #expect(values.feet == 4)
        #expect(values.inches == 0)
    }

    /// A height in feet and inches is a single question, which the server reads as a quantity in inches.
    @Test
    func heightInFeetAndInchesExportsAsQuantityInInches() throws {
        let entry = DashboardEntryQuestionnaire(.bodyMassIndex, writeAccess: { _ in .allowed }, heightUnit: .foot())
        let exported = try ModelsR4.Questionnaire(entry.questionnaire)
        let items = (exported.item ?? []).flatMap { [$0] + ($0.item ?? []) }
        let height = try #require(items.first { $0.linkId.value?.string == DashboardEntryQuestionnaire.LinkID.height })
        #expect(height.type.value == .quantity)
        let unitOption = height.extension?.first {
            $0.url.value?.url.absoluteString == "http://hl7.org/fhir/StructureDefinition/questionnaire-unitOption"
        }
        guard case .coding(let unit)? = unitOption?.value else {
            Issue.record("The height has no unit")
            return
        }
        #expect(unit.code?.value?.string == HeightInFeetAndInchesQuestionKind.unitCode)
    }
}
