//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveLocalization
@testable import GroveStudy
import GroveStudyDefinition
@testable import MyHeartCounts
import SwiftData
import UniformTypeIdentifiers


/// A participant's study enrollment, read as the app reads its own: from a `StudyManager`, here one in memory.
///
/// Nothing may configure the study manager: it would start HealthKit collection, and remove the study bundles of every enrollment
/// it doesn't know from the app's container.
@MainActor
struct TestEnrollment {
    let studyManager = StudyManager(persistence: .inMemory)
    let studyID = UUID()

    /// Stores an enrollment in `revision` of the study, as the first step of `StudyManager.enroll(in:enrollmentDate:)` does.
    func enroll(revision: UInt = 1) throws {
        try withStudyBundle(revision: revision) { studyBundle in
            let enrollment = try GroveStudy::StudyEnrollment(enrollmentDate: ExchangeHarness.start, studyBundle: studyBundle)
            studyManager.modelContext.insert(enrollment)
            try studyManager.modelContext.save()
            try removeStudyBundleCopy(of: enrollment)
        }
    }

    /// Moves the enrollment on to `revision` of the study, as `StudyManager.informAboutStudies(_:)` does.
    func update(toRevision revision: UInt) throws {
        try withStudyBundle(revision: revision) { studyBundle in
            for enrollment in studyManager.studyEnrollments {
                try enrollment.updateStudyBundle(studyBundle)
                try studyManager.modelContext.save()
                try removeStudyBundleCopy(of: enrollment)
            }
        }
    }

    func leave() throws {
        for enrollment in studyManager.studyEnrollments {
            studyManager.modelContext.delete(enrollment)
        }
        try studyManager.modelContext.save()
    }

    /// An enrollment copies its study bundle into the app's container, where no test needs it.
    private func removeStudyBundleCopy(of enrollment: GroveStudy::StudyEnrollment) throws {
        try FileManager.default.removeItem(at: enrollment.studyBundleUrl)
    }

    private func withStudyBundle(revision: UInt, _ body: (StudyBundle) throws -> Void) throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, conformingTo: .studyBundle)
        defer {
            try? FileManager.default.removeItem(at: url)
        }
        try body(try StudyBundle.writeToDisk(
            at: url,
            definition: StudyDefinition(
                studyRevision: revision,
                metadata: .init(
                    id: studyID,
                    title: [:],
                    explanationText: [:],
                    shortExplanationText: [:],
                    participationCriterion: true
                ),
                components: [],
                componentSchedules: []
            ),
            files: []
        ))
    }
}
