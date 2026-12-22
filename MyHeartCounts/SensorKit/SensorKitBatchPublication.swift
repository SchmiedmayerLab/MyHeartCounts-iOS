//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveFHIRContract
import GroveFoundation
import GroveSensorKit
import GroveSensorKitFHIR
import MyHeartCountsShared
import OSLog


/// Used to control where SensorKit batch files get published/uploaded to.
enum SensorKitBatchUploader: Sendable {
    /// Hands the batch file to ``ManagedFileUpload``, which then stages it for upload to firebase storage.
    case fileUpload(ManagedFileUpload)
    /// for testing purposes only, in order to be able to inject a custom file staging implementation when firebase isn't available.
    case _custom(@Sendable ( // swiftlint:disable:this identifier_name
        _ file: URL,
        _ category: ManagedFileUpload.Category,
        _ accountDataGeneration: Int,
        _ metadata: [String: String]
    ) async throws -> Void)
    
    /// Durably stages one batch file for upload under `category`, fenced to `accountDataGeneration`, with `metadata`
    /// attached to the uploaded file.
    func stageFile(at url: URL, category: ManagedFileUpload.Category, accountDataGeneration: Int, metadata: [String: String]) async throws {
        switch self {
        case .fileUpload(let managedFileUpload):
            try await managedFileUpload.stage(url, category: category, accountDataGeneration: accountDataGeneration, metadata: metadata)
        case ._custom(let handler):
            try await handler(url, category, accountDataGeneration, metadata)
        }
    }
}


/// Stable publication facts shared by every record in one fetched SensorKit batch.
struct SensorKitBatchPublication: Sendable {
    let sourceToken: String
    let batchKey: String
    let destination: FHIRExchangeDestination
    let info: SensorKit.BatchInfo
    /// Where the batch's records go.
    let uploader: SensorKitBatchUploader

    /// The conversion instant of a batch first seen here; ``batchFacts(currentTimeZone:)`` gives the one its records state.
    private let conversionInstant: Date
    /// The conversion facts of a batch first seen here; ``batchFacts(currentTimeZone:)`` gives those its records state.
    private let currentFacts: @Sendable () async throws -> ConversionFacts
    private let acquisitionBatch: SensorKit.AcquisitionBatchCoordinate
    private let deviceProductType: String
    private let subject: FHIRExchangeSubject
    private let stateStore: FHIRExchangeStateStore

    init(
        sensor: some AnySensor,
        batchInfo: SensorKit.BatchInfo,
        subject: FHIRExchangeSubject,
        destination: FHIRExchangeDestination,
        stateStore: FHIRExchangeStateStore,
        uploader: SensorKitBatchUploader,
        conversionInstant: Date = .now,
        currentFacts: @escaping @Sendable () async throws -> ConversionFacts
    ) throws {
        guard let sourceToken = SensorKitCatalog.current.entry(for: sensor)?.sourceToken else {
            throw SensorKitRecordError.sourceTypeNotAdmitted(sensor.id)
        }
        self.sourceToken = sourceToken
        self.destination = destination
        self.info = batchInfo
        self.uploader = uploader
        self.conversionInstant = conversionInstant
        self.currentFacts = currentFacts
        self.acquisitionBatch = batchInfo.acquisitionBatch
        self.deviceProductType = batchInfo.device.productType
        self.subject = subject
        self.stateStore = stateStore
        self.batchKey = stateStore.sensorKitBatchKey(
            subject: subject,
            acquisitionBatch: batchInfo.acquisitionBatch,
            sourceToken: sourceToken,
            deviceProductType: batchInfo.device.productType
        )
    }

    /// The identities of the records `uploads` publishes, in order, once each record's retry evidence, and its
    /// supplemental evidence if it has any, are checked against the bytes first seen at its position in the batch.
    ///
    /// Every record is checked, and every digest first seen recorded, in one transaction of the retry state, so a
    /// batch costs one rewrite of that state rather than one per record.
    ///
    /// - throws: `FHIRExchangeStateError.retryContentChanged` naming the first record whose bytes differ from those
    ///     first seen at its acquisition coordinate: the batch can then never be acknowledged as it was first delivered.
    func sourceRecordIDs(of uploads: [SensorKitRecordUpload]) throws -> [SensorKitSourceRecordID] {
        guard !uploads.isEmpty else {
            return []
        }
        // A publication may outlive the fetch task which created it. Fence every state mutation
        // against logout/account cleanup rather than relying only on the initial snapshot.
        try destination.validateCurrentAccount()
        let records = uploads.map { upload in
            FHIRExchangeStateStore.SensorRetryEvidence(
                sourceRecordID: derivedSourceRecordID(ordinal: upload.ordinal),
                evidence: upload.retryEvidence,
                supplementalEvidence: upload.supplementalRetryEvidence
            )
        }
        try stateStore.verifySensorRetryDigests(records, batchKey: batchKey)
        return records.map(\.sourceRecordID)
    }

    /// Checks that no earlier attempt prepared the record at `ordinal`, whose preparation Grove just refused.
    ///
    /// - throws: `FHIRExchangeStateError.retryContentChanged` when an earlier attempt recorded the record's bytes: the
    ///     record it prepared, and may have exported, can then never be reproduced, so the batch fails as on any drift.
    func verifyRefusal(ofRecord ordinal: Int) throws {
        try destination.validateCurrentAccount()
        try stateStore.verifySensorRecordWasNeverPrepared(batchKey: batchKey, sourceRecordID: derivedSourceRecordID(ordinal: ordinal))
    }

    private func derivedSourceRecordID(ordinal: Int) -> SensorKitSourceRecordID {
        SensorKitSourceRecordID.derived(
            acquisitionBatch: acquisitionBatch,
            sourceToken: sourceToken,
            deviceProductType: deviceProductType,
            recordOrdinal: UInt64(ordinal)
        )
    }

    /// What the batch's records state on every delivery: `currentTimeZone` and this publication's conversion instant, current
    /// facts and devices when the batch is first published, and the same facts on every redelivery, as they are persisted with
    /// the batch's retry state, so a redelivery repeats every record version.
    func batchFacts(currentTimeZone: TimeZone = .current) async throws -> FHIRExchangeStateStore.SensorBatchFacts {
        try destination.validateCurrentAccount()
        return try stateStore.sensorBatchFacts(
            batchKey,
            currentTimeZone: currentTimeZone,
            conversionInstant: conversionInstant,
            conversionFacts: try await currentFacts(),
            devices: SensorBatchDevices(info)
        )
    }

    /// The exporter of the batch's records, stating `facts`, which ``batchFacts(currentTimeZone:)`` gives.
    ///
    /// Building it reads the identity secret.
    func exporter(stating facts: ConversionFacts) throws -> SensorKitFHIRExporter {
        try stateStore.sensorKitExporter(subject: subject, facts: facts)
    }

    /// Publishes the batch through `upload` and acknowledges its cursor through `acknowledge`, as one step.
    ///
    /// In order:
    /// 1. `upload` publishes the batch's records. A failure leaves the batch pending.
    /// 2. `acknowledge` makes the batch's cursor durable. Until it succeeds, the batch's retry state stays, so a redelivery
    ///    restates the batch byte for byte and still fails closed on drift.
    /// 3. The batch's retry state is dropped. A failure is only logged: the cursor is already durable, and a transient
    ///    cleanup failure must not make the acknowledged batch look unpublished or trigger a false retry.
    func publishAndAcknowledge(
        upload: () async throws -> Void,
        acknowledge: () async throws -> Void
    ) async throws {
        try await upload()
        try await acknowledge()
        do {
            try stateStore.completeSensorBatch(batchKey)
        } catch {
            logger.error("Could not clean acknowledged SensorKit FHIR state: \(error)")
        }
    }
}


extension MyHeartCountsStandard {
    func sensorKitBatchPublication(
        for sensor: some AnySensor,
        batchInfo: SensorKit.BatchInfo
    ) async throws -> SensorKitBatchPublication {
        let accountDataGeneration = LocalPreferencesStore.standard[.accountDataGeneration]
        let subject = try await firebaseConfiguration.fhirExchangeSubject
        let destination = try FHIRExchangeDestination.capture(
            accountID: subject.identity.value,
            accountDataGeneration: accountDataGeneration
        )
        let studyManager = studyManager
        return try SensorKitBatchPublication(
            sensor: sensor,
            batchInfo: batchInfo,
            subject: subject,
            destination: destination,
            stateStore: fhirExchangeStateStore(accountDataGeneration: accountDataGeneration),
            uploader: .fileUpload(managedFileUpload),
            currentFacts: {
                // The batch then stays pending, and is delivered again.
                guard let study = await studyManager?.enrolledStudy else {
                    throw FHIRExchangeStateError.missingStudyEnrollment
                }
                return try await .current(study: study)
            }
        )
    }

    /// Drops the retry-only state of every batch of `sensor` once Grove abandoned its pending batches.
    ///
    /// The abandoned range is fetched again under fresh acquisition coordinates, so none of those
    /// batches can ever be retried. The key of an abandoned batch is unknown at this point (Grove
    /// refuses to deliver it again), hence the state of all of the sensor's batches is dropped.
    func abandonSensorKitBatches(for sensor: some AnySensor) async throws {
        guard let sourceToken = SensorKitCatalog.current.entry(for: sensor)?.sourceToken else {
            throw SensorKitRecordError.sourceTypeNotAdmitted(sensor.id)
        }
        let subject = try await firebaseConfiguration.fhirExchangeSubject
        try fhirExchangeStateStore(
            accountDataGeneration: LocalPreferencesStore.standard[.accountDataGeneration]
        ).abandonSensorBatches(subject: subject, sourceToken: sourceToken)
    }
}


/// Whether `error` means that a sensor's pending batch can never be acknowledged, because a retry no longer reproduces it:
/// either SensorKit no longer returns the batch's exact delivery boundary, a record's bytes changed at its acquisition coordinate,
/// or the zone the batch was first published in no longer resolves.
private func cannotReplayPendingBatch(after error: any Error) -> Bool {
    if let error = error as? SensorKit.QueryAnchorAcknowledgementError {
        return error == .pendingBatchMismatch
    }
    switch error as? FHIRExchangeStateError {
    case .retryContentChanged, .invalidPersistedTimeZone:
        return true
    default:
        return false
    }
}


/// Abandons the pending batches of `sensor` if `error` means a retry can no longer reproduce them: `discard` makes
/// Grove give them up, then `dropRetryState` removes their retry-only state.
///
/// The next fetch reads an abandoned range again under fresh acquisition coordinates. Records already published from an abandoned
/// batch stay published, so up to one batch may be uploaded twice; that is preferable to the sensor never advancing again.
/// The retry state stays when `discard` fails, as the batches are then still pending.
///
/// - returns: Whether the batches were abandoned.
@discardableResult
func abandonPendingSensorKitBatches(
    of sensor: some AnySensor,
    after error: any Error,
    discard: () async throws -> Void,
    dropRetryState: () async throws -> Void
) async -> Bool {
    guard cannotReplayPendingBatch(after: error) else {
        return false
    }
    do {
        try await discard()
    } catch {
        logger.error("Failed to discard the pending batches of SensorKit sensor '\(sensor.id)': \(error)")
        return false
    }
    do {
        try await dropRetryState()
    } catch {
        // Only retry-only state is left behind, which the next account cleanup removes.
        logger.error("Could not clean abandoned SensorKit FHIR state: \(error)")
    }
    return true
}
