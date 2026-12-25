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
import MHCStudyDefinition
@testable import MyHeartCounts
import OSLog
import Testing


/// The step of the account-data cleanup that removes the previous account's enrollment: until it succeeded, no health data is
/// accepted, and it only ever removes the enrollment of an account that logged out.
@Suite
@MainActor
struct UnenrollmentAfterLogoutTests {
    private let enrollment: TestEnrollment
    private let preferences = TestAccountPreferences()

    private var isEnrolled: Bool {
        get throws {
            try !enrollment.studyManager.studyEnrollments.isEmpty
        }
    }

    init() throws {
        enrollment = try TestEnrollment()
        preferences.store[.enrolledStudyVariant] = .imperial
    }

    /// As `performLogoutCleanup` does, once the logout went through.
    private func logOut() {
        preferences.logOut(rotatingTo: 1)
        preferences.store[.pendingUnenrollmentRequired] = true
    }

    /// The app's cleanup with this step only, and without the parts of `StudyManager.unenroll(from:)` that need the app's other modules.
    private func cleanUp(beforeRemoving: @escaping @MainActor () throws -> Void = {}) async throws {
        try await MyHeartCountsStandard.clearAccountData(
            [
                .init("study enrollment") {
                    try await MyHeartCountsStandard.finishPendingUnenrollment(
                        from: enrollment.studyManager,
                        preferences: preferences.store
                    ) { _, studyEnrollment in
                        try beforeRemoving()
                        try enrollment.remove(studyEnrollment)
                    }
                }
            ],
            preferences: preferences.store,
            logger: Logger(subsystem: "edu.stanford.MyHeartCounts.unitTests", category: "UnenrollmentAfterLogoutTests")
        )
    }

    /// What the next account finds: whether its HealthKit deliveries are staged (`true`) or consumed (`false`); throws while they are
    /// kept for later.
    private func acceptsHealthKitDelivery() throws -> Bool {
        try MyHeartCountsStandard.shouldAcceptHealthKitDelivery(
            signedIn: true,
            studyManager: enrollment.studyManager,
            preferences: preferences.store
        )
    }

    /// The enrollment is still there, and with it everything that keeps the next account from using it.
    private func expectUnfinished() throws {
        #expect(try isEnrolled)
        #expect(preferences.store[.pendingUnenrollmentRequired])
        #expect(preferences.store[.pendingAccountDataCleanupRequired])
        #expect(preferences.store[.enrolledStudyVariant] == .imperial)
        #expect(throws: MyHeartCountsStandard.HealthObservationUploadError.self) {
            try acceptsHealthKitDelivery()
        }
    }

    private func expectFinished() throws {
        #expect(try !isEnrolled)
        #expect(!preferences.store[.pendingUnenrollmentRequired])
        #expect(!preferences.store[.pendingAccountDataCleanupRequired])
        #expect(preferences.store[.enrolledStudyVariant] == nil)
        #expect(try !acceptsHealthKitDelivery())
    }

    /// The enrollments can't be fetched at the logout, and can be at the next login.
    @Test
    func anEnrollmentThatCannotBeFetchedIsRemovedLater() async throws {
        try enrollment.enroll()
        logOut()
        try enrollment.breakStore()
        await #expect(throws: (any Error).self) {
            try await cleanUp()
        }
        try enrollment.repairStore()
        try expectUnfinished()

        try await cleanUp()
        try expectFinished()
    }

    /// The enrollment can be fetched at the logout, but its removal can't be saved. The next attempt still finds it, although it was
    /// already deleted in memory.
    @Test
    func anEnrollmentWhoseRemovalCannotBeSavedIsRemovedLater() async throws {
        try enrollment.enroll()
        logOut()
        await #expect(throws: (any Error).self) {
            try await cleanUp(beforeRemoving: enrollment.breakStore)
        }
        try enrollment.repairStore()
        try expectUnfinished()

        try await cleanUp()
        try expectFinished()
    }

    /// `.willLogOut` requires a cleanup before the logout has succeeded. A participant whose logout didn't get further than that is
    /// still signed in, and stays enrolled.
    @Test
    func anInterruptedLogoutKeepsTheEnrollment() async throws {
        try enrollment.enroll()
        preferences.logOut(rotatingTo: 1)
        try await cleanUp()
        #expect(!preferences.store[.pendingAccountDataCleanupRequired])
        #expect(preferences.store[.enrolledStudyVariant] == .imperial)
        #expect(try acceptsHealthKitDelivery())
    }

    /// Nor does a cleanup remove the enrollment of the next account, which can only enroll once the previous one's is gone.
    @Test
    func theNextAccountsEnrollmentIsKept() async throws {
        try enrollment.enroll()
        logOut()
        try await cleanUp()
        try expectFinished()

        try enrollment.enroll()
        preferences.logOut(rotatingTo: 2)
        try await cleanUp()
        #expect(try acceptsHealthKitDelivery())
    }
}
