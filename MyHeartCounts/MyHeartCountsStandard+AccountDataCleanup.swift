//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveFoundation
import GroveStudy
import SwiftData


/// When the cleanup of a previous account's data runs, and what it does about that account's enrollment.
extension MyHeartCountsStandard {
    /// Removes the previous account's enrollment, and the saved study configuration with it, if its logout went through.
    ///
    /// Until this succeeded, ``enroll(in:)`` refuses to enroll the next account, so any enrollment is still the previous one's.
    @MainActor
    static func finishPendingUnenrollment(
        from studyManager: StudyManager?,
        preferences: LocalPreferencesStore,
        unenroll: @MainActor (StudyManager, GroveStudy::StudyEnrollment) async throws -> Void = { try await $0.unenroll(from: $1) }
    ) async throws {
        guard preferences[.pendingUnenrollmentRequired] else {
            // A cleanup is also pending after a logout that failed or was interrupted. That participant is still signed in, and
            // stays enrolled.
            return
        }
        guard let studyManager else {
            throw NSError(mhcErrorCode: .unspecified, localizedDescription: "Missing StudyManager")
        }
        for enrollment in try studyManager.studyEnrollments {
            let modelContext = enrollment.modelContext
            do {
                try await unenroll(studyManager, enrollment)
            } catch {
                // If saving failed, the enrollment is deleted in memory but not in the database. The next attempt has to find it.
                modelContext?.rollback()
                throw error
            }
        }
        DeferredConfigLoading.clearEnrolledConfiguration(in: preferences)
        preferences[.pendingUnenrollmentRequired] = false
    }

    /// Runs `cleanUp` if a cleanup is pending, after waiting for one that is already running.
    ///
    /// The logout, the next login and the next enrollment all call this, and can overlap. Only one cleanup runs at a time, and it
    /// is over once this returns: it can't remove anything that the caller creates afterwards.
    func runAccountDataCleanup(
        preferences: LocalPreferencesStore = .standard,
        _ cleanUp: @escaping @Sendable () async throws -> Void
    ) async throws {
        while let runningAccountDataCleanup {
            _ = await runningAccountDataCleanup.result
        }
        guard preferences[.pendingAccountDataCleanupRequired] else {
            return
        }
        // A task of its own, so that a caller that gets cancelled doesn't leave the cleanup half done.
        let cleanup = Swift::Task {
            defer {
                runningAccountDataCleanup = nil
            }
            try await cleanUp()
        }
        runningAccountDataCleanup = cleanup
        try await cleanup.value
    }
}
