//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GRDB
import Grove
import GroveFHIRContract
import GroveFoundation
import GroveHealthKit
import GroveHealthKitFHIR
import GroveTesting
import HealthKit
@testable import MyHeartCounts
import Testing


/// Which exporter the holder gives a batch, and what staging does with it: `forTesting` staging answers these lookups itself, so
/// these tests stage as production does, through a holder that reads a test's participant and enrollment.
@Suite
struct HealthKitExporterHolderTests {
    private let enrollment: TestEnrollment
    private let holder = HealthKitExporterHolder()

    init() throws {
        enrollment = TestEnrollment()
        holder.testing = .init(
            subject: try ExchangeHarness.subject,
            studyManager: enrollment.studyManager,
            stateStore: FHIRExchangeStateStore()
        )
    }

    /// One deletion, as the anchored query reports it.
    private static func deleteSample(in staging: HealthUploadStaging) async throws {
        try await staging.add([try HKDeletedObject.make(uuid: UUID())], ofType: .stepCount, deletedAfter: nil)
    }

    private static func generation() -> Int {
        LocalPreferencesStore.standard[.accountDataGeneration]
    }

    /// Drains every staged deletion under `subject`, which may leave only through `stage`, returning how often it did.
    @discardableResult
    private static func drainDeletions(
        from staging: HealthUploadStaging,
        subject: FHIRExchangeSubject
    ) async throws -> Int {
        var staged = 0
        _ = try await HealthUploadStagingUploader.drainPendingDeletions(
            from: staging,
            before: .distantFuture,
            maximumChunks: nil,
            subject: subject,
            stage: { _ in
                staged += 1
            },
            stageUnreadable: { url in
                Issue.record("A valid retraction left as \(url.lastPathComponent)")
            },
            integrityEvents: { event in
                Issue.record("A healthy chunk reported \(event.kind.rawValue)")
            }
        )
        return staged
    }

    /// Without an enrollment there is no exporter: before the participant enrolls, after they left, and while no study manager is
    /// loaded.
    @Test
    func aParticipantWhoIsNotEnrolledHasNoExporter() async throws {
        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            _ = try await holder.current(forBatchOf: Self.generation())
        }

        try await enrollment.enroll()
        _ = try await holder.current(forBatchOf: Self.generation())
        try await enrollment.leave()
        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            _ = try await holder.healthKitExporter(forBatchOf: Self.generation())
        }

        try await enrollment.enroll()
        holder.testing?.studyManager = nil
        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            _ = try await holder.current(forBatchOf: Self.generation())
        }
    }

    /// The exporter is kept from batch to batch, and replaced once the enrollment or the account is another.
    @Test
    func theExporterIsKeptUntilTheEnrollmentOrTheAccountChanges() async throws {
        try await enrollment.enroll(revision: 1)
        let first = try await holder.current(forBatchOf: Self.generation())
        #expect(first.facts.study == .init(id: enrollment.studyID.uuidString, revision: 1))
        #expect(try await holder.healthKitExporter(forBatchOf: Self.generation()) === first.exporter)

        try await enrollment.update(toRevision: 2)
        let updated = try await holder.current(forBatchOf: Self.generation())
        #expect(updated.facts.study == .init(id: enrollment.studyID.uuidString, revision: 2))
        #expect(updated.exporter !== first.exporter)

        holder.testing?.subject = try ExchangeHarness.otherSubject
        let other = try await holder.current(forBatchOf: Self.generation())
        #expect(other.subject.isNamed(by: try ExchangeHarness.otherSubject.identity))
        #expect(other.exporter !== updated.exporter)
    }

    /// A batch captured under another generation never exports through the exporter of this one, earlier or later.
    @Test
    func holderRefusesABatchOfAnotherGeneration() async throws {
        try await enrollment.enroll()
        _ = try await holder.current(forBatchOf: Self.generation())
        for captured in [Self.generation() - 1, Self.generation() + 1] {
            await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
                _ = try await holder.current(forBatchOf: captured)
            }
            await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
                _ = try await holder.healthKitExporter(forBatchOf: captured)
            }
        }
    }

    /// Without an exporter a delivery stages nothing and throws, which keeps its anchor, so it is delivered again.
    @Test
    func deliveryWithoutAnExporterStagesNothing() async throws {
        let staging = await HealthUploadStaging.staging(over: holder)

        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            try await Self.deleteSample(in: staging)
        }
        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            try await staging.add([ExchangeHarness.steps(0)])
        }
        #expect(try staging.isEmpty)
    }

    /// An exporter of another generation is refused for each thing staging asks of it.
    @Test
    func stagingRefusesAnExporterOfAnotherGeneration() async throws {
        try await enrollment.enroll()
        let staging = await HealthUploadStaging.staging(over: holder)
        let captured = Self.generation() + 1

        await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
            _ = try await staging.stagingExporter(accountDataGeneration: captured)
        }
        await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
            _ = try await staging.stagingSubject(accountDataGeneration: captured)
        }
        await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
            _ = try await staging.retractionExporter(subject: ExchangeHarness.subject, accountDataGeneration: captured)
        }
    }

    /// Every row stores the subject the holder's exporter was built for.
    @Test
    func rowsStoreTheHoldersSubject() async throws {
        try await enrollment.enroll()
        let staging = await HealthUploadStaging.staging(over: holder)
        let subject = try ExchangeHarness.subject

        try await staging.add([ExchangeHarness.steps(0)])
        try await Self.deleteSample(in: staging)

        let (samples, deletions) = try staging.writeForTesting { db in
            (try HealthUploadStaging.PendingSampleRecord.fetchAll(db), try HealthUploadStaging.PendingDeletionRecord.fetchAll(db))
        }
        #expect(samples.map(\.subjectSystem) == [subject.identity.system.rawValue])
        #expect(samples.map(\.subjectValue) == [subject.identity.value])
        #expect(deletions.map(\.subjectSystem) == [subject.identity.system.rawValue])
        #expect(deletions.map(\.subjectValue) == [subject.identity.value])
    }

    /// The holder's exporter retracts only for the subject it was built for.
    @Test
    func retractionExporterIsTheHoldersOwnSubjects() async throws {
        try await enrollment.enroll()
        let staging = await HealthUploadStaging.staging(over: holder)

        _ = try await staging.retractionExporter(subject: ExchangeHarness.subject, accountDataGeneration: Self.generation())
        await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
            _ = try await staging.retractionExporter(subject: ExchangeHarness.otherSubject, accountDataGeneration: Self.generation())
        }
    }

    /// An account that changes mid-drain is transient: the drain fails and leaves the chunk, stages nothing, and the next drain
    /// under the account retracts it.
    @Test
    func accountChangeMidDrainLeavesTheChunkForTheNextDrain() async throws {
        try await enrollment.enroll()
        let staging = await HealthUploadStaging.staging(over: holder)
        let subject = try ExchangeHarness.subject
        try await Self.deleteSample(in: staging)

        holder.testing?.subject = try ExchangeHarness.otherSubject
        await #expect(throws: FHIRExchangeDestinationError.accountChanged) {
            try await Self.drainDeletions(from: staging, subject: subject)
        }
        #expect(try staging.fetchCount(of: HealthUploadStaging.PendingDeletionRecord.self) == 1)

        holder.testing?.subject = subject
        #expect(try await Self.drainDeletions(from: staging, subject: subject) == 1)
        #expect(try staging.isEmpty)
    }
}
