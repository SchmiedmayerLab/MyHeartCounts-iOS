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
            let entry = DashboardEntryQuestionnaire(kind, writeAccess: writeAccess)
            let exported = try ModelsR4.Questionnaire(entry.questionnaire)
            #expect(exported.url?.value?.url == kind.url)
        }
    }
}
