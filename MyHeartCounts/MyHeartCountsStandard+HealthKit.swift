//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Algorithms
import FHIRModelsExtensions
import FirebaseFirestore
import Foundation
import GroveAccount
import GroveFHIRContract
import GroveFoundation
import GroveHealthKit
import GroveHealthKitFHIR
import GroveStudy
import HealthKit
import ModelsR4
import MyHeartCountsShared
import OSLog
import UserNotifications


extension LocalPreferenceKeys {
    static let sendHealthSampleUploadNotifications = LocalPreferenceKey<Bool>("sendHealthSampleUploadNotifications", default: false)
    
    static let sendSensorKitUploadNotifications = LocalPreferenceKey<Bool>("sendSensorKitUploadNotifications", default: false)
    
    /// the last-seen value of the ``GroveAccount/AccountDetails/enableDebugMode`` account key value.
    ///
    /// we need this to be able to access the account key value immediately after launch,
    /// where it typically isn't yet available if the account details haven't yet been delivered to the Standard.
    static let lastSeenIsDebugModeEnabledAccountKey = LocalPreferenceKey<Bool>("lastSeenIsDebugModeEnabledAccountKey", default: false)
}


extension MyHeartCountsStandard: HealthKitConstraint {
    static var enableDebugHealthKitNotifications: Bool {
        let prefs = LocalPreferencesStore.standard
        return prefs[.lastSeenIsDebugModeEnabledAccountKey] && prefs[.sendHealthSampleUploadNotifications]
    }
    
    var enableDebugSensorKitNotifications: Bool {
        let prefs = LocalPreferencesStore.standard
        return prefs[.lastSeenIsDebugModeEnabledAccountKey] && prefs[.sendSensorKitUploadNotifications]
    }
    
    func handleNewSamples<Sample>(
        _ addedSamples: some Collection<Sample> & Sendable,
        ofType sampleType: SampleType<Sample>
    ) async throws -> HealthKitAnchorCommitAction? {
        if sampleType.id == SampleType.electrocardiogram.id {
            let dates = addedSamples.map(\.startDate)
            await ecgTaskCompletion?.handleNewECGs(recordedAt: dates)
        }
        try await Self.handleNewSamples(addedSamples, through: healthObservationUploadDependencies)
        return nil
    }


    func handleDeletedObjects<Sample>(
        _ deletedObjects: some Collection<HKDeletedObject> & Sendable,
        ofType sampleType: SampleType<Sample>,
        deletedAfter: Date?
    ) async throws -> HealthKitAnchorCommitAction? {
        try await Self.handleDeletedObjects(
            deletedObjects,
            ofType: sampleType,
            deletedAfter: deletedAfter,
            through: healthObservationUploadDependencies
        )
        return nil
    }
}


extension MyHeartCountsStandard {
    enum HealthObservationUploadError: Error {
        case healthDataCollectionUnavailable
        /// A HealthKit sample was routed to ``HealthObservationUploadStrategy/directFirestore``, which takes
        /// self-modelled observations only, or a self-modelled observation to a strategy that takes exchange records only.
        case unsupportedStrategy
    }

    enum HealthObservationUploadStrategy {
        case queueLocally
        /// Directly writes the observation to firestore, as a document
        ///
        /// - Note: Should be used sparingly; the default upload path should be ``queueLocally`` or ``firebaseStorage``.
        case directFirestore
        case firebaseStorage
        /// Clinical records: exported with the files HealthKit stores with them, and uploaded as
        /// ``UploadBatchArchive``s that carry those files beside their Bundles (see ``ClinicalRecordAttachments``).
        case clinicalRecordArchive
    }

    /// What uploading health observations reaches beyond the observations themselves.
    ///
    /// The upload functions take it as an argument, so tests run every path of a HealthKit batch without a signed-in
    /// account, Firebase or the app's exporter holder.
    struct HealthObservationUploadDependencies: Sendable {
        /// Whether a live HealthKit delivery is staged (`true`) or consumed without staging (`false`); throws while
        /// the account cannot take one yet, so Grove keeps the delivery's anchor.
        let acceptsHealthKitDelivery: @Sendable () async throws -> Bool
        /// The signed-in participant the observations are attributed to.
        let subject: @Sendable () async throws -> FHIRExchangeSubject
        /// The study the participant is enrolled in, which observations the app models itself state; `nil` while they aren't
        /// enrolled.
        let enrolledStudy: @Sendable () async -> ConversionFacts.Study?
        /// Stages the observations of the HealthKit types MHC models, one row each.
        let staging: HealthUploadStaging
        /// The store an ECG's waveform and symptoms are fetched from.
        let healthKit: HealthKit
        /// The exporter of an upload file's HealthKit samples, fenced to `accountDataGeneration`; called only for a file
        /// that has HealthKit samples.
        let exporter: @Sendable (_ accountDataGeneration: Int) async throws -> HealthKitFHIRExporter
        /// Durably stages one upload file of new observations for `accountDataGeneration`.
        let stageFile: @Sendable (_ file: URL, _ accountDataGeneration: Int) async throws -> Void
        /// Durably stages one `unreadable_` object of new observations for `accountDataGeneration`.
        let stageUnreadableFile: @Sendable (_ file: URL, _ accountDataGeneration: Int) async throws -> Void
        /// Where the uploads are logged.
        let logger: Logger
        /// The instant an upload's observations are converted at.
        var now: @Sendable () -> Date = { .now }
    }

    nonisolated private static let directFirestoreUploadDefaultBatchSize = 100

    /// The app's: the signed-in account, the staging, the exporter, and the live health uploads.
    private var healthObservationUploadDependencies: HealthObservationUploadDependencies {
        let firebaseConfiguration = firebaseConfiguration
        let exporterHolder = healthKitExporterHolder
        let managedFileUpload = managedFileUpload
        let studyManager = studyManager
        return HealthObservationUploadDependencies(
            acceptsHealthKitDelivery: {
                try await self.shouldAcceptHealthKitDelivery
            },
            subject: {
                try await firebaseConfiguration.fhirExchangeSubject
            },
            enrolledStudy: {
                await studyManager?.enrolledStudy
            },
            staging: healthUploadStaging,
            healthKit: healthKit,
            exporter: { accountDataGeneration in
                try await exporterHolder.healthKitExporter(forBatchOf: accountDataGeneration)
            },
            stageFile: { file, accountDataGeneration in
                try await managedFileUpload.stage(file, category: .liveHealthUpload, accountDataGeneration: accountDataGeneration)
            },
            stageUnreadableFile: { file, accountDataGeneration in
                try await managedFileUpload.stage(file, category: .unreadableHealthUpload, accountDataGeneration: accountDataGeneration)
            },
            logger: logger
        )
    }
    
    /// The extensions of every observation the app models itself, for a participant enrolled in `study`.
    static func defaultHealthObservationFHIRExtensions(study: ConversionFacts.Study?) -> [any FHIRExtensionBuilderProtocol] {
        [.sampleUploadTimeZone, .mhcStudyRevision(study), .mhcAppRevision]
    }

    /// Determines how a health observation / resource should be persisted when uploading it to firebase.
    static func uploadStrategy(forSampleType identifier: String) -> HealthObservationUploadStrategy {
        if identifier == TimedWalkingTestResult.sampleTypeIdentifier {
            return .directFirestore
        }
        // Before the HealthKit types MHC stages: a staged row holds a record's Bundle only, never its files.
        if ClinicalRecordAttachments.isClinicalRecordType(identifier) {
            return .clinicalRecordArchive
        }
        return switch MHCSampleType(sampleTypeIdentifier: identifier) {
        case nil:
            .firebaseStorage
        case .healthKit:
            .queueLocally
        case .custom:
            .directFirestore
        }
    }
    
    /// The one document address every health observation is written to, validated before use.
    static func healthObservationDocument(
        forSampleType sampleTypeIdentifier: String,
        id: String,
        destination: FHIRExchangeDestination
    ) throws -> FirebaseFirestore.DocumentReference {
        try destination.validateCurrentAccount()
        return FirebaseConfiguration.usersCollection
            .document(destination.accountID)
            .collection("HealthObservations_\(sampleTypeIdentifier)")
            .document(id)
    }

    func uploadHealthObservation(_ observation: some HealthObservation & Sendable) async throws {
        try await uploadHealthObservations(CollectionOfOne(observation))
    }
    
    /// Uploads ``HealthObservation``s to the backend.
    ///
    /// - parameter observations: The health observations that should be uploaded.
    /// - parameter uploadStrategy: How the observations should be uploaded. Specify `nil` (the default) to have the function determine a suitable upload destination.
    func uploadHealthObservations(
        _ observations: consuming some Collection<some HealthObservation & Sendable> & Sendable,
        uploadStrategy: HealthObservationUploadStrategy? = nil
    ) async throws {
        try await Self.uploadHealthObservations(
            consume observations,
            accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration],
            uploadStrategy: uploadStrategy,
            through: healthObservationUploadDependencies
        )
    }
}


extension MyHeartCountsStandard {
    /// Handles one live HealthKit delivery: stages it when the account accepts it, and consumes it without staging
    /// otherwise.
    static func handleNewSamples(
        _ samples: consuming some Collection<some HealthObservation & Sendable> & Sendable,
        through dependencies: HealthObservationUploadDependencies
    ) async throws {
        guard try await dependencies.acceptsHealthKitDelivery() else {
            return
        }
        try await uploadHealthObservations(
            consume samples,
            accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration],
            uploadStrategy: nil,
            through: dependencies
        )
    }

    /// Handles one live HealthKit delivery of deletions: stages them when the account accepts them, and consumes them without
    /// staging otherwise.
    static func handleDeletedObjects<Sample>(
        _ deletedObjects: some Collection<HKDeletedObject> & Sendable,
        ofType sampleType: SampleType<Sample>,
        deletedAfter: Date?,
        through dependencies: HealthObservationUploadDependencies
    ) async throws {
        guard try await dependencies.acceptsHealthKitDelivery() else {
            return
        }
        try await dependencies.staging.add(deletedObjects, ofType: sampleType, deletedAfter: deletedAfter)
    }

    /// Uploads `observations` by `uploadStrategy`, or the strategy their sample type takes.
    static func uploadHealthObservations<Observations: Collection & Sendable>( // swiftlint:disable:this function_body_length cyclomatic_complexity
        _ observations: consuming Observations,
        accountDataGeneration: Int,
        uploadStrategy: HealthObservationUploadStrategy?,
        through dependencies: HealthObservationUploadDependencies
    ) async throws where Observations.Element: HealthObservation {
        guard !observations.isEmpty, let sampleTypeIdentifier = observations.first?.sampleTypeIdentifier else {
            return
        }
        try Swift::Task.checkCancellation()
        try FHIRExchangeDestination.validateWrites(for: accountDataGeneration)
        guard observations.allSatisfy({ $0.sampleTypeIdentifier == sampleTypeIdentifier }) else {
            // in the unlikely case of the caller passing in heterogeneous health observations, we process each sample type individually
            try await withThrowingTaskGroup(of: Void.self) { taskGroup in
                let bySampleType = observations.grouped(by: \.sampleTypeIdentifier)
                for (_, observations) in bySampleType {
                    taskGroup.addTask {
                        try await Self.uploadHealthObservations(
                            observations,
                            accountDataGeneration: accountDataGeneration,
                            uploadStrategy: uploadStrategy,
                            through: dependencies
                        )
                    }
                }
                try await taskGroup.waitForAll()
            }
            return
        }
        let conversionInstant = dependencies.now()
        let subject = try await dependencies.subject()
        let destination = try FHIRExchangeDestination.capture(
            accountID: subject.identity.value,
            accountDataGeneration: accountDataGeneration
        )
        let uploadStrategy = uploadStrategy ?? Self.uploadStrategy(forSampleType: sampleTypeIdentifier)
        switch uploadStrategy {
        case .queueLocally:
            try await dependencies.staging.add(
                observations,
                commonSampleType: sampleTypeIdentifier,
                accountDataGeneration: accountDataGeneration
            )
        case .firebaseStorage:
            let numObservations = observations.count
            dependencies.logger.notice("Uploading \(numObservations) observations of type '\(sampleTypeIdentifier)' via archive upload")
            let triggerDidUploadNotification = await showDebugWillUploadHealthDataUploadEventNotification(
                for: .new(sampleTypeTitle: sampleTypeIdentifier, count: numObservations, uploadStrategy: uploadStrategy)
            )
            try destination.validateCurrentAccount()
            // Only HealthKit samples build the exporter, and with it read the identity secret and the app facts.
            let exporter = dependencies.exporter
            var records: [HealthUploadBatch.ArchivedRecord] = []
            _ = try await Observations.Element.export(
                consume observations,
                at: conversionInstant,
                recordProvider: .healthKit(dependencies.healthKit),
                exporter: try await exporter(accountDataGeneration),
                study: await dependencies.enrolledStudy()
            ) { entry in
                records.append(HealthUploadBatch.ArchivedRecord(
                    record: try entry.exchangeRecord(),
                    timeRange: entry.sampleTimeRange
                ))
            }
            guard !records.isEmpty else {
                return
            }
            try await HealthUploadBatch.stageArchives(records, sampleType: sampleTypeIdentifier, packedAt: conversionInstant) { url in
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                try await dependencies.stageFile(url, accountDataGeneration)
            } stageUnreadable: { url in
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                try await dependencies.stageUnreadableFile(url, accountDataGeneration)
            }
            await triggerDidUploadNotification()
        case .clinicalRecordArchive:
            let triggerDidUploadNotification = await showDebugWillUploadHealthDataUploadEventNotification(
                for: .new(sampleTypeTitle: sampleTypeIdentifier, count: observations.count, uploadStrategy: uploadStrategy)
            )
            try await uploadClinicalRecords(
                consume observations,
                sampleType: sampleTypeIdentifier,
                at: conversionInstant,
                destination: destination,
                through: dependencies
            )
            await triggerDidUploadNotification()
        case .directFirestore:
            // Self-modelled observations only: they need no exporter, so neither the identity secret nor the app
            // facts. A HealthKit sample asks for one and is refused here.
            var entries: [PreparedHealthObservationFHIRPayload.Entry] = []
            _ = try await Observations.Element.export(
                consume observations,
                at: conversionInstant,
                recordProvider: .healthKit(dependencies.healthKit),
                exporter: { () throws -> HealthKitFHIRExporter in
                    throw HealthObservationUploadError.unsupportedStrategy
                }(),
                study: await dependencies.enrolledStudy()
            ) { entry in
                entries.append(entry)
            }
            for chunk in entries.chunks(ofCount: Self.directFirestoreUploadDefaultBatchSize) {
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                let triggerDidUploadNotification = await showDebugWillUploadHealthDataUploadEventNotification(
                    for: .new(sampleTypeTitle: sampleTypeIdentifier, count: chunk.count, uploadStrategy: uploadStrategy)
                )
                let firestoreBatch = Firestore.firestore().batch()
                var documents: [FirebaseFirestore.DocumentReference] = []
                for entry in chunk {
                    guard case .resource(let resource) = entry.content else {
                        throw HealthObservationUploadError.unsupportedStrategy
                    }
                    let document = try Self.healthObservationDocument(
                        forSampleType: entry.sourceTypeIdentifier,
                        id: entry.sourceID.uuidString,
                        destination: destination
                    )
                    dependencies.logger.notice("Uploading Health Resource to \(document.path)")
                    try firestoreBatch.setData(from: resource, forDocument: document)
                    documents.append(document)
                }
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                await enqueue(firestoreBatch, writingTo: documents, logger: dependencies.logger, didUpload: triggerDidUploadNotification)
            }
        }
    }
    
    /// Queues `batch` in Firestore's local cache, without waiting for the server's acknowledgement.
    /// Awaiting it would prevent an offline participant from completing a walk test.
    ///
    /// Once this returns, the batch is in the cache, i.e. it's uploaded even if the app gets closed.
    ///
    /// - parameter documents: The documents the batch writes to.
    /// - parameter didUpload: Called once the server has acknowledged the batch, if the app is still running then.
    nonisolated static func enqueue(
        _ batch: WriteBatch,
        writingTo documents: [FirebaseFirestore.DocumentReference],
        logger: Logger,
        didUpload: @escaping @Sendable () async -> Void = {}
    ) async {
        batch.commit { error in
            if let error {
                logger.error("Uploading health observations failed: \(error)")
            } else {
                Swift::Task {
                    await didUpload()
                }
            }
        }
        // `commit` returns before Firestore has written the batch into its cache. Firestore works through its operations one after the other,
        // so once it answers this read, the batch has been written.
        _ = try? await documents.last?.getDocument(source: .cache)
    }
}


extension MyHeartCountsStandard {
    private enum HealthDocumentChange {
        case new(sampleTypeTitle: String, count: Int, uploadStrategy: HealthObservationUploadStrategy)
        case deleted(sampleTypeTitle: String, count: Int)
    }
    
    private static func notificationLabel(for uploadStrategy: HealthObservationUploadStrategy) -> String {
        switch uploadStrategy {
        case .queueLocally:
            "queueLocally"
        case .directFirestore:
            "direct"
        case .firebaseStorage:
            "storage"
        case .clinicalRecordArchive:
            "clinicalRecordArchive"
        }
    }
    
    /// - returns: A closure that should be called upon completion of the uploads, and will replaces the "will upload" notifications with "did upload" notifications.
    private static func showDebugWillUploadHealthDataUploadEventNotification(
        for change: HealthDocumentChange
    ) async -> @Sendable () async -> Void {
        guard enableDebugHealthKitNotifications else {
            return {}
        }
        @Sendable
        func imp(stage: String) async -> String {
            let notificationCenter = UNUserNotificationCenter.current()
            let content = UNMutableNotificationContent()
            switch change {
            case let .new(sampleTypeTitle, count, uploadStrategy):
                content.title = "\(stage) upload new health observations"
                content.body = "\(count) new observations for \(sampleTypeTitle). mode: \(Self.notificationLabel(for: uploadStrategy))"
            case let .deleted(sampleTypeTitle, count):
                content.title = "\(stage) delete health observations"
                content.body = "\(count) deleted observations for \(sampleTypeTitle)"
            }
            let identifier = UUID().uuidString
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            try? await notificationCenter.add(request)
            return identifier
        }
        
        let notificationId = await imp(stage: "Will")
        return {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationId])
            _ = await imp(stage: "Did")
        }
    }
}


// MARK: FHIR Observation Metadata

extension FHIRExtensionURL {
    /// Url of a FHIR Extension containing the user's time zone when uploading a FHIR `Observation`.
    static let sampleUploadTimeZone = try! Self( // swiftlint:disable:this force_try
        "https://myheartcounts.stanford.edu/fhir/core/sampleUploadTimeZone"
    )
}


extension FHIRExtensionBuilderProtocol where Self == FHIRExtensionBuilder<Void> {
    static var sampleUploadTimeZone: Self {
        .init { resource in
            let ext = Extension(
                url: FHIRExtensionURL.sampleUploadTimeZone,
                value: .string(TimeZone.current.identifier.asFHIRStringPrimitive())
            )
            resource.append(extension: ext, behaviour: .replace)
        }
    }
}
