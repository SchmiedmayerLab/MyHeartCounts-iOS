//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveAccount
import GroveFoundation
import GroveStudy


/// Whether health data is collected, which only happens for a signed-in participant who is enrolled.
extension MyHeartCountsStandard {
    var shouldCollectHealthData: Bool {
        get async {
            guard !LocalPreferencesStore.standard[.pendingAccountDataCleanupRequired] else {
                return false
            }
            guard let account, let studyManager else {
                return false
            }
            // we might continue receiving Health data for a bit after unenrolling; we want to ignore these.
            // if the enrollments can't be fetched, nothing is collected now, and the next run collects the same data.
            return await MainActor.run {
                account.signedIn && (try? studyManager.studyEnrollments.isEmpty) == false
            }
        }
    }

    /// Whether a live HealthKit delta may be acknowledged to Grove.
    ///
    /// Being signed in without an enrollment intentionally consumes late delivery after an
    /// unenrollment. Missing account state is temporary and must retain the query anchor, and so must enrollments that
    /// can't be fetched.
    var shouldAcceptHealthKitDelivery: Bool {
        get async throws {
            guard let account, let studyManager else {
                throw HealthObservationUploadError.healthDataCollectionUnavailable
            }
            return try await MainActor.run {
                try Self.shouldAcceptHealthKitDelivery(signedIn: account.signedIn, studyManager: studyManager)
            }
        }
    }

    /// Whether the participant is enrolled, which decides if a live HealthKit delivery is staged or consumed.
    ///
    /// - throws: While nobody is signed in, while the cleanup after a logout is pending, or if the enrollments can't be fetched:
    ///     none of these means that the participant left the study, so the delivery must not be consumed.
    @MainActor
    static func shouldAcceptHealthKitDelivery(
        signedIn: Bool,
        studyManager: StudyManager,
        preferences: LocalPreferencesStore = .standard
    ) throws -> Bool {
        guard signedIn, !preferences[.pendingAccountDataCleanupRequired] else {
            throw HealthObservationUploadError.healthDataCollectionUnavailable
        }
        return try !studyManager.studyEnrollments.isEmpty
    }
}
