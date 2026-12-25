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
import SQLite3
import SwiftData
import Testing
import UniformTypeIdentifiers


/// A participant's study enrollment, read as the app reads its own: from a `StudyManager`, here one with a store of its own in a
/// temporary directory.
///
/// Nothing may configure the study manager: it would start HealthKit collection, and remove the study bundles of every enrollment
/// it doesn't know from the app's container.
@MainActor
final class TestEnrollment {
    let studyManager: StudyManager
    let studyID = UUID()
    private let storeDirectory: URL
    private let storeURL: URL

    nonisolated init() throws {
        storeDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        storeURL = storeDirectory.appending(path: "GroveStudy.sqlite", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        studyManager = StudyManager(modelConfiguration: ModelConfiguration(schema: StudyManager.modelSchema, url: storeURL))
    }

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
            for enrollment in try studyManager.studyEnrollments {
                try enrollment.updateStudyBundle(studyBundle)
                try studyManager.modelContext.save()
                try removeStudyBundleCopy(of: enrollment)
            }
        }
    }

    func leave() throws {
        for enrollment in try studyManager.studyEnrollments {
            try remove(enrollment)
        }
    }

    /// Removes a stored enrollment, as the last step of `StudyManager.unenroll(from:)` does.
    func remove(_ enrollment: GroveStudy::StudyEnrollment) throws {
        studyManager.modelContext.delete(enrollment)
        try studyManager.modelContext.save()
    }

    /// Makes every fetch and every save of the enrollments fail until ``repairStore()``, by renaming their table behind SwiftData's
    /// back.
    func breakStore() throws {
        try execute("ALTER TABLE ZSTUDYENROLLMENT RENAME TO UNREACHABLE")
        #expect(throws: (any Error).self) {
            try studyManager.studyEnrollments
        }
    }

    /// Undoes ``breakStore()``: the enrollments are there again, as they were last saved.
    func repairStore() throws {
        try execute("ALTER TABLE UNREACHABLE RENAME TO ZSTUDYENROLLMENT")
    }

    private func execute(_ statement: String) throws {
        var database: OpaquePointer?
        defer {
            sqlite3_close(database)
        }
        try #require(sqlite3_open(storeURL.path(percentEncoded: false), &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK)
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

    deinit {
        try? FileManager.default.removeItem(at: storeDirectory)
    }
}
