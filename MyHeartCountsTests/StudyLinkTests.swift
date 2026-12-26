//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FHIRModelsExtensions
import Foundation
import GroveFHIRContract
import GroveFoundation
import GroveHealthKit
import GroveHealthKitFHIR
import GroveSensorKit
import HealthKit
import ModelsR4
@testable import MyHeartCounts
import OSLog
import Testing


/// While a participant is enrolled, every record converted from HealthKit links the study, at whatever moment it is converted
/// (MyHeartCounts-iOS#301).
@Suite
struct StudyLinkTests {
    /// A way HealthKit samples leave the device, each of which gets its exporter from the holder.
    enum Path: CaseIterable {
        /// A live delivery staged as rows.
        case liveRows
        /// A live delivery uploaded as a file.
        case liveFile
        /// A batch of the historical export.
        case historicalExport
    }

    private let enrollment: TestEnrollment
    private let holder = HealthKitExporterHolder()
    private let samples = (0..<3).map(ExchangeHarness.steps)

    init() throws {
        enrollment = try TestEnrollment()
        holder.testing = .init(
            subject: try ExchangeHarness.subject,
            studyManager: enrollment.studyManager,
            stateStore: FHIRExchangeStateStore()
        )
    }

    /// The study each Observation of an exchange Bundle links, with the protocol revision; `nil` for one without the link.
    private static func linkedStudies(in json: Data) throws -> [MyHeartCounts::ConversionFacts.Study?] {
        let entries = try JSONDecoder().decode(ModelsR4.Bundle.self, from: json).entry ?? []
        func entry<R: Resource>(_: R.Type, at reference: String?) -> R? {
            entries.first { $0.fullUrl?.value?.url.absoluteString == reference }?.resource?.get(if: R.self)
        }
        return try entries.compactMap { $0.resource?.get(if: Observation.self) }.map { observation in
            guard case .reference(let link) = observation
                .extensions(for: "http://hl7.org/fhir/StructureDefinition/workflow-researchStudy").first?.value else {
                return nil
            }
            let study = try #require(entry(ResearchStudy.self, at: link.reference?.value?.string))
            let plan = try #require(entry(PlanDefinition.self, at: study.protocol?.first?.reference?.value?.string))
            let system = FHIRExchangeIdentifiers.researchStudy.rawValue
            let identifier = try #require(study.identifier?.first { $0.system?.value?.url.absoluteString == system })
            return .init(
                id: try #require(identifier.value?.value?.string),
                revision: try #require(plan.version?.value.flatMap { UInt($0.string) })
            )
        }
    }

    private func linkedStudy(revision: UInt) -> MyHeartCounts::ConversionFacts.Study {
        .init(id: enrollment.studyID.uuidString.lowercased(), revision: revision)
    }

    /// Exports ``samples`` through `path`, returning the Bundles they leave as.
    private func export(through path: Path) async throws -> [Data] {
        let files = StagedUploadFiles()
        let staging = await HealthUploadStaging.staging(over: holder)
        switch path {
        case .liveRows:
            try await MyHeartCountsStandard.handleNewSamples(samples, through: dependencies(staging: staging, files: files))
            return Array(try staging.drainStagedSamples().values)
        case .liveFile:
            try await MyHeartCountsStandard.uploadHealthObservations(
                samples,
                accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration],
                uploadStrategy: .firebaseStorage,
                through: dependencies(staging: staging, files: files)
            )
        case .historicalExport:
            let holder = holder
            let uploader = HealthKitSamplesFHIRUploader(healthKit: HealthKit()) { accountDataGeneration in
                try await holder.healthKitExporter(forBatchOf: accountDataGeneration)
            } stage: { file, _ in
                try files.stage(file)
            } stageUnreadable: { file, _ in
                Issue.record("Unexpected unreadable object \(file.lastPathComponent)")
            }
            try await uploader.process(samples, of: .stepCount)
        }
        return files.all
    }

    /// What the app's own deliveries reach: the enrollment decides whether a delivery is taken, and the holder supplies the exporter.
    private func dependencies(
        staging: HealthUploadStaging,
        files: StagedUploadFiles
    ) -> MyHeartCountsStandard.HealthObservationUploadDependencies {
        let studyManager = enrollment.studyManager
        let holder = holder
        return MyHeartCountsStandard.HealthObservationUploadDependencies(
            acceptsHealthKitDelivery: {
                try await MyHeartCountsStandard.shouldAcceptHealthKitDelivery(signedIn: true, studyManager: studyManager)
            },
            subject: {
                try ExchangeHarness.subject
            },
            enrolledStudy: {
                await studyManager.enrolledStudy
            },
            staging: staging,
            healthKit: HealthKit(),
            exporter: { accountDataGeneration in
                try await holder.healthKitExporter(forBatchOf: accountDataGeneration)
            },
            stageFile: { file, _ in
                try files.stage(file)
            },
            stageUnreadableFile: { file, _ in
                Issue.record("Unexpected unreadable object \(file.lastPathComponent)")
            },
            logger: Logger(subsystem: "edu.stanford.MyHeartCounts.tests", category: "StudyLink")
        )
    }

    private func expectLinks(to study: MyHeartCounts::ConversionFacts.Study, in bundles: [Data]) throws {
        let linkedStudies = try bundles.flatMap(Self.linkedStudies)
        #expect(linkedStudies == Array(repeating: study, count: samples.count))
    }

    /// A launch: the participant enrolled earlier, and HealthKit delivers before the app has done anything else.
    @Test(arguments: Path.allCases)
    func theFirstBatchOfALaunchLinksTheStudy(path: Path) async throws {
        try await enrollment.enroll()
        try expectLinks(to: linkedStudy(revision: 1), in: try await export(through: path))
    }

    /// The first enrollment: an exporter without a study is in use since the onboarding, and the first batch arrives as soon as the
    /// enrollment is stored, before the rest of the enrolling is done.
    @Test(arguments: Path.allCases)
    func aBatchRightAfterEnrollingLinksTheStudy(path: Path) async throws {
        let onboarding = try await holder.current(forBatchOf: LocalPreferencesStore.standard[.accountDataGeneration])
        #expect(onboarding.facts.study == nil)
        try await enrollment.enroll()
        try expectLinks(to: linkedStudy(revision: 1), in: try await export(through: path))
    }

    /// A batch after a study update links the new revision, though the exporter of the old one was in use.
    @Test(arguments: Path.allCases)
    func aBatchAfterAStudyUpdateLinksTheNewRevision(path: Path) async throws {
        try await enrollment.enroll(revision: 1)
        try expectLinks(to: linkedStudy(revision: 1), in: try await export(through: path))
        try await enrollment.update(toRevision: 2)
        try expectLinks(to: linkedStudy(revision: 2), in: try await export(through: path))
    }

    /// A value entered in MHC and not saved to the Health app comes only once, so it is staged also before the participant enrolls,
    /// as the height and weight in the onboarding are. It links the study as soon as there is one.
    @Test
    func anEntryBeforeEnrollingIsStagedWithoutAStudy() async throws {
        let staging = await HealthUploadStaging.staging(over: holder)
        func stagedLinks(ofEntry index: Int) async throws -> [MyHeartCounts::ConversionFacts.Study?] {
            try await MyHeartCountsStandard.uploadHealthObservations(
                [UnsavedHealthKitSample(ExchangeHarness.steps(index))],
                accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration],
                uploadStrategy: nil,
                through: dependencies(staging: staging, files: StagedUploadFiles())
            )
            return try staging.drainStagedSamples().values.flatMap(Self.linkedStudies)
        }
        #expect(try await stagedLinks(ofEntry: 0) == [nil])
        try await enrollment.enroll()
        #expect(try await stagedLinks(ofEntry: 1) == [linkedStudy(revision: 1)])
    }

    /// Signed in without an enrollment, a live delivery is still consumed without staging anything.
    @Test
    func aDeliveryAfterLeavingTheStudyIsConsumed() async throws {
        try await enrollment.enroll()
        try await enrollment.leave()
        #expect(try await export(through: .liveRows).isEmpty)
    }

    /// A failed fetch of the enrollments doesn't mean that the participant left the study: a live delivery fails without staging
    /// anything, so HealthKit delivers it again.
    @Test
    func aDeliveryWhileTheEnrollmentsCannotBeFetchedFails() async throws {
        try await enrollment.enroll()
        try await enrollment.breakStore()
        let staging = await HealthUploadStaging.staging(over: holder)
        let dependencies = dependencies(staging: staging, files: StagedUploadFiles())
        await #expect(throws: (any Error).self) {
            try await MyHeartCountsStandard.handleNewSamples(samples, through: dependencies)
        }
        await #expect(throws: (any Error).self) {
            try await MyHeartCountsStandard.handleDeletedObjects(
                try samples.map { try HKDeletedObject.make(uuid: $0.uuid) },
                ofType: .stepCount,
                deletedAfter: nil,
                through: dependencies
            )
        }
        #expect(try staging.drainStagedSamples().isEmpty)
        #expect(try staging.fetchNextDrainChunk(of: HealthUploadStaging.PendingDeletionRecord.self, before: .distantFuture, limit: 1) == nil)
    }

    /// Nor may a value entered in MHC be lost then, as it comes only once: it is staged without its study.
    @Test
    func anEntryWhileTheEnrollmentsCannotBeFetchedIsStagedWithoutAStudy() async throws {
        try await enrollment.enroll()
        try await enrollment.breakStore()
        let staging = await HealthUploadStaging.staging(over: holder)
        try await MyHeartCountsStandard.uploadHealthObservations(
            [UnsavedHealthKitSample(ExchangeHarness.steps(0))],
            accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration],
            uploadStrategy: nil,
            through: dependencies(staging: staging, files: StagedUploadFiles())
        )
        #expect(try staging.drainStagedSamples().values.flatMap(Self.linkedStudies) == [nil])
    }

    /// A batch that finds no enrollment although the gate let it through converts nothing and fails, so it is delivered again.
    @Test(arguments: [Path.liveFile, .historicalExport])
    func aBatchWithoutAStudyToLinkFails(path: Path) async throws {
        await #expect(throws: FHIRExchangeStateError.missingStudyEnrollment) {
            try await export(through: path)
        }
    }

    /// The study is read from the enrollment as it stands.
    @Test
    func theEnrolledStudyIsTheEnrollmentsOwn() async throws {
        #expect(await enrollment.studyManager.enrolledStudy == nil)
        try await enrollment.enroll(revision: 3)
        #expect(await enrollment.studyManager.enrolledStudy == .init(id: enrollment.studyID.uuidString, revision: 3))
        try await enrollment.leave()
        #expect(await enrollment.studyManager.enrolledStudy == nil)
    }

    /// A SensorKit batch first published without a study, by a build that could, keeps stating none until it is acknowledged: a
    /// redelivery repeats every byte. The next batch states the study.
    @Test
    func aSensorKitBatchPublishedWithoutAStudyIsRetriedWithoutOne() async throws {
        let harness = SensorKitPublicationHarness(sensor: Sensor.deviceUsage, sequence: 53)
        let reports = [DeviceUsageFHIRExchangeTests.report()]
        let enrolled = try MyHeartCounts::ConversionFacts.testing()
        let withoutStudy = MyHeartCounts::ConversionFacts(application: try enrolled.application, host: try enrolled.host, study: nil)
        let uploads = RecordedSensorKitUploads()
        let first = try harness.publication(uploads: uploads, facts: withoutStudy)
        try await DeviceUsageFHIRExchangeTests.upload(reports, publication: first)

        let redelivered = RecordedSensorKitUploads()
        let redelivery = try harness.publication(uploads: redelivered, facts: enrolled)
        #expect(try await redelivery.batchFacts().conversionFacts == withoutStudy)
        try await DeviceUsageFHIRExchangeTests.upload(reports, publication: redelivery)
        #expect(redelivered.all == uploads.all)

        try harness.store.completeSensorBatch(first.batchKey)
        #expect(try await redelivery.batchFacts().conversionFacts == enrolled)
    }

    /// An observation the app models itself states the study it is given, and none while there is none.
    @Test
    func aSelfModelledObservationStatesTheStudy() async throws {
        let lipids = QuantitySample(
            id: UUID(),
            sampleType: .custom(.bloodLipids),
            unit: QuantitySample.SampleType.custom(.bloodLipids).displayUnit,
            value: 50,
            startDate: ExchangeHarness.start,
            endDate: ExchangeHarness.start
        )
        for study in [linkedStudy(revision: 4), nil] {
            var resources: [Data] = []
            _ = try await QuantitySample.export(
                [lipids],
                at: ExchangeHarness.start,
                recordProvider: .healthKit(HealthKit()),
                exporter: try ExchangeHarness().exporter(),
                study: study
            ) { entry in
                guard case .resource(let resource) = entry.content else {
                    return
                }
                resources.append(try JSONEncoder().encode(resource))
            }
            let observation = try JSONDecoder().decode(Observation.self, from: try #require(resources.first))
            let url = FHIRExtensionURL.mhcStudyEnrollmentInfo
            let stated = observation.extensions(for: url.r4).first?.extension ?? []
            guard let study else {
                #expect(stated.isEmpty)
                continue
            }
            #expect(stated.map(\.url) == [url.appending(component: "study-id").r4, url.appending(component: "study-revision").r4])
            #expect(stated.first?.value == .string(study.id.asFHIRStringPrimitive()))
            #expect(stated.last?.value == .integer(4))
        }
    }
}
