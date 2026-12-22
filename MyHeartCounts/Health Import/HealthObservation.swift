//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FHIRModelsExtensions
import Foundation
import GroveFHIRContract
import GroveHealthKit
import GroveHealthKitFHIR
import HealthKit
import ModelsR4
import MyHeartCountsShared


// swiftlint:disable:next file_types_order
protocol HealthObservation: Sendable { // might want to rename this (@lukas); the resulting ResourceProxy is not necessarily an Observation...)
    var id: UUID { get }
    var sampleTypeIdentifier: String { get }

    /// Converts `batch`, calling `receive` with each entry as soon as it is produced.
    ///
    /// HealthKit samples go through ``HealthKitFHIRExporter/exportBatch(_:at:using:receive:)`` under the exporter
    /// `exporter` returns; observations the app models itself become the resources they model and never call
    /// `exporter`, so they upload even while no HealthKit exporter is available. They state `study`, the study the participant
    /// is enrolled in, which HealthKit samples never evaluate, as their exporter states its own.
    static func export( // swiftlint:disable:this function_parameter_count
        _ batch: some Collection<Self>,
        at instant: Date,
        recordProvider: HealthKitFHIRExporter.RecordProvider,
        exporter: @autoclosure () async throws -> HealthKitFHIRExporter,
        study: @autoclosure () async throws -> ConversionFacts.Study?,
        receive: (PreparedHealthObservationFHIRPayload.Entry) throws -> Void
    ) async throws -> HealthKitBatchExport
}


/// A health observation whose FHIR representation My Heart Counts builds itself.
///
/// Covers only app-produced observations for which no Grove adapter exists, such as active-task
/// results and dashboard measurements. SensorKit exchange uses the Grove SensorKit adapters.
protocol SelfModelledHealthObservation: HealthObservation {
    func resource(
        issuedDate: ModelsR4.FHIRPrimitive<ModelsR4.Instant>?,
        extensions: [any FHIRExtensionBuilderProtocol]
    ) throws -> ModelsR4.ResourceProxy
}


/// What converting health observations produces, one entry at a time.
enum PreparedHealthObservationFHIRPayload {
    /// One converted observation, as it is uploaded.
    struct Entry {
        enum Content {
            /// A Grove exchange record: staged as its validated bytes, `ExchangeRecord.json`, and uploaded packed into a Bundle.
            case record(ExchangeRecord)
            /// A resource the app modelled itself, encoded when it is uploaded.
            case resource(AnyEncodable)
        }

        let content: Content
        let sourceID: UUID
        let sourceTypeIdentifier: String
        /// The time span the entry's sample covers, which its upload archive's batch info sums up; `nil` for a resource
        /// the app modelled itself.
        var sampleTimeRange: Swift::Range<Date>?

        /// The entry's exchange record.
        ///
        /// - throws: ``MyHeartCountsStandard/HealthObservationUploadError/unsupportedStrategy`` for a resource the app
        ///     modelled itself, which neither staging nor a Bundle takes.
        func exchangeRecord() throws -> ExchangeRecord {
            guard case .record(let record) = content else {
                throw MyHeartCountsStandard.HealthObservationUploadError.unsupportedStrategy
            }
            return record
        }
    }

    /// One record the adapter permanently refuses, kept so a batch never drops it silently.
    struct Refusal: Sendable {
        let sourceID: UUID
        let reason: HealthKitConversionError
    }
}


/// What one batch's HealthKit export left behind besides its entries.
struct HealthKitBatchExport: Sendable {
    /// Nothing exported.
    static let empty = Self(refusals: [], warnings: HealthKitFHIRExporter.WarningReport())

    /// The samples Grove refused; each costs only itself.
    let refusals: [PreparedHealthObservationFHIRPayload.Refusal]
    /// The kinds of warning the batch's records raised, logged once for the batch rather than once per sample.
    let warnings: HealthKitFHIRExporter.WarningReport
}


extension HKSample: HealthObservation {
    var id: UUID {
        uuid
    }

    var sampleTypeIdentifier: String {
        sampleType.identifier
    }

    /// The time span the sample covers.
    var sampleTimeRange: Swift::Range<Date> {
        Swift::min(startDate, endDate)..<Swift::max(startDate, endDate)
    }
    
    static func export( // swiftlint:disable:this function_parameter_count
        _ batch: some Collection<some HKSample>,
        at instant: Date,
        recordProvider: HealthKitFHIRExporter.RecordProvider,
        exporter: @autoclosure () async throws -> HealthKitFHIRExporter,
        study _: @autoclosure () async throws -> ConversionFacts.Study?,
        receive: (PreparedHealthObservationFHIRPayload.Entry) throws -> Void
    ) async throws -> HealthKitBatchExport {
        guard !batch.isEmpty else {
            return .empty
        }
        let exporter = try await exporter()
        return try await HealthKitExportLog.record(.live, samples: HealthKitExportLog.counts(batch), exporter: exporter) {
            try await exporter.exportBatch(batch, at: instant, recordProvider: recordProvider, receive: receive)
        }
    }
}


extension TimedWalkingTestResult: SelfModelledHealthObservation {
    static let sampleTypeIdentifier = "MHCHealthObservationTimedWalkingTestResultIdentifier"

    var sampleTypeIdentifier: String {
        Self.sampleTypeIdentifier
    }
}


// MARK: Conversion

extension SelfModelledHealthObservation {
    static func export( // swiftlint:disable:this function_parameter_count
        _ batch: some Collection<Self>,
        at instant: Date,
        recordProvider _: HealthKitFHIRExporter.RecordProvider,
        exporter _: @autoclosure () async throws -> HealthKitFHIRExporter,
        study: @autoclosure () async throws -> ConversionFacts.Study?,
        receive: (PreparedHealthObservationFHIRPayload.Entry) throws -> Void
    ) async throws -> HealthKitBatchExport {
        guard !batch.isEmpty else {
            return .empty
        }
        // Once per batch, not per observation: creating FHIR date/time primitives from a `Date` was measured to be expensive.
        let issuedAt = try FHIRPrimitive<ModelsR4.Instant>(.init(date: instant, timeZone: .current))
        let study = try await study()
        for observation in batch {
            try Swift::Task.checkCancellation()
            try receive(try observation.fhirEntry(issuedAt: issuedAt, study: study))
        }
        return .empty
    }

    /// The resource this observation models, issued at `issuedAt` and carrying MHC's default extensions, which state `study`.
    private func fhirResource(issuedAt: FHIRPrimitive<ModelsR4.Instant>, study: ConversionFacts.Study?) throws -> AnyEncodable {
        let resourceProxy = try resource(
            issuedDate: issuedAt,
            extensions: MyHeartCountsStandard.defaultHealthObservationFHIRExtensions(study: study)
        )
        return AnyEncodable(FHIRResource(resourceProxy.get()).encodableUnderlyingResource)
    }

    /// ``fhirResource(issuedAt:study:)`` as an upload entry.
    private func fhirEntry(
        issuedAt: FHIRPrimitive<ModelsR4.Instant>,
        study: ConversionFacts.Study?
    ) throws -> PreparedHealthObservationFHIRPayload.Entry {
        PreparedHealthObservationFHIRPayload.Entry(
            content: .resource(try fhirResource(issuedAt: issuedAt, study: study)),
            sourceID: id,
            sourceTypeIdentifier: sampleTypeIdentifier
        )
    }
}


extension HealthKitFHIRExporter {
    /// Used to obtain a `HKSample`'s `HealthKitFHIRExporter.Record`
    enum RecordProvider {
        /// Fetches the sample's record from HealthKit.
        /// The records as HealthKit holds them.
        ///
        /// Grove never queries HealthKit, so an ECG's waveform and correlated symptoms are fetched here; each
        /// symptom becomes a record of its own. Every other sample is its own record.
        ///
        /// A clinical record's files are copied into `attachmentDirectory` too, together with the FHIR resource of a record that
        /// has any (see ``ClinicalRecordAttachments``). The caller removes the directory once it has archived them. A clinical
        /// record without a directory is refused, as its files would otherwise be lost.
        case healthKit(HealthKit, attachmentDirectory: URL? = nil)
        /// The records of samples MHC created and couldn't save into HealthKit (see ``UnsavedHealthKitSample``).
        ///
        /// Each sample is its own record, which states MHC as the sample's source, as HealthKit would have had MHC
        /// saved it. A sample other than a quantity sample or a correlation is refused.
        case unsavedSamples
        /// Exists solely for testing purposes.
        case _custom( // swiftlint:disable:this identifier_name
            getNumVoltages: (HKSample) -> Int,
            getRecord: (HKSample) async throws -> HealthKitFHIRExporter.Record
        )
        
        func voltageMeasurements(for sample: HKSample) -> Int {
            switch self {
            case .healthKit:
                (sample as? HKElectrocardiogram)?.numberOfVoltageMeasurements ?? 0
            case .unsavedSamples:
                0
            case ._custom(let getNumVoltages, getRecord: _):
                getNumVoltages(sample)
            }
        }
        
        func record(for sample: HKSample) async throws -> Record {
            switch self {
            case let .healthKit(healthKit, attachmentDirectory):
                if let clinicalRecord = sample as? HKClinicalRecord {
                    guard let attachmentDirectory else {
                        throw ClinicalRecordAttachments.Failure.noAttachmentDirectory
                    }
                    return try await ClinicalRecordAttachments.record(
                        of: clinicalRecord,
                        attachments: try await ClinicalRecordAttachments.copy(
                            of: clinicalRecord,
                            from: healthKit.healthStore,
                            into: attachmentDirectory
                        ),
                        in: attachmentDirectory
                    )
                }
                guard let electrocardiogram = sample as? HKElectrocardiogram else {
                    return .sample(sample)
                }
                async let voltageMeasurements = electrocardiogram.rawVoltageMeasurements(from: healthKit.healthStore)
                async let correlatedSymptoms = electrocardiogram.correlatedSymptomSamples(from: healthKit)
                return .electrocardiogram(
                    electrocardiogram,
                    voltages: try await voltageMeasurements,
                    symptoms: Record.ElectrocardiogramSymptoms(try await correlatedSymptoms)
                )
            case .unsavedSamples:
                switch sample {
                case let sample as HKQuantitySample:
                    return .unsavedSample(.quantitySample(sample))
                case let sample as HKCorrelation:
                    return .unsavedSample(.correlation(sample))
                default:
                    throw UnsavedHealthKitSample.UnsupportedSampleError(sampleTypeIdentifier: sample.sampleType.identifier)
                }
            case ._custom(getNumVoltages: _, let getRecord):
                return try await getRecord(sample)
            }
        }
    }
    
    /// The most ECG voltage measurements one batch export holds at once: 8 ECGs of 30 s at 512 Hz.
    ///
    /// A batch is split into exporter calls only at this bound and at ``openFileBudget``, so a batch without ECGs and without
    /// clinical records that have files is always one call. The on-device memory check confirms the value.
    static let voltageBudget = 8 * 15_360

    /// The most clinical records with files one exporter call takes.
    ///
    /// Each of them keeps a file open until it has been exported (see ``ClinicalRecordAttachments/record(of:attachments:in:)``), and iOS
    /// limits how many files an app may have open; a delivery can hold any number of clinical records.
    static let openFileBudget = 32

    /// The refusal of the sample `sourceID`, which is logged without the sample's HealthKit UUID, as that must not propagate
    /// into logs.
    private static func refusal(
        of sourceID: UUID,
        sampleType: String,
        reason: HealthKitConversionError
    ) -> PreparedHealthObservationFHIRPayload.Refusal {
        let diagnostic = reason.diagnostic
        logger.error("Grove refused a \(sampleType) sample: \(diagnostic.code) at \(diagnostic.location)")
        return PreparedHealthObservationFHIRPayload.Refusal(sourceID: sourceID, reason: reason)
    }

    /// The record `recordProvider` gives for `sample`, or `nil` if Grove refuses it already then, which adds to `refusals`:
    /// writing a clinical record's FHIR resource into a file refuses what exporting the record would.
    private static func record(
        for sample: HKSample,
        from recordProvider: RecordProvider,
        refusals: inout [PreparedHealthObservationFHIRPayload.Refusal]
    ) async throws -> Record? {
        do {
            return try await recordProvider.record(for: sample)
        } catch let reason as HealthKitConversionError {
            refusals.append(refusal(of: sample.uuid, sampleType: sample.sampleType.identifier, reason: reason))
            return nil
        }
    }

    /// Hands a record's entry to `receive`, with the time span `timeRange` of its sample, or returns the refusal.
    private static func deliver(
        _ export: Export,
        timeRange: Swift::Range<Date>?,
        to receive: (PreparedHealthObservationFHIRPayload.Entry) throws -> Void
    ) throws -> PreparedHealthObservationFHIRPayload.Refusal? {
        switch export.outcome {
        case .record(let record):
            try receive(PreparedHealthObservationFHIRPayload.Entry(
                content: .record(record),
                sourceID: export.source.uuid,
                sourceTypeIdentifier: export.source.typeIdentifier,
                sampleTimeRange: timeRange
            ))
            return nil
        case .refused(let reason):
            return refusal(of: export.source.uuid, sampleType: export.source.typeIdentifier, reason: reason)
        }
    }

    /// Exports one batch of HealthKit samples in as few exporter calls as ``voltageBudget`` and ``openFileBudget`` allow,
    /// calling `receive` with each record's entry as soon as it is produced.
    ///
    /// A sample Grove refuses costs only itself: it is logged and reported in ``HealthKitBatchExport/refusals``. The
    /// records' warnings are counted by kind across every call into ``HealthKitBatchExport/warnings`` and logged once,
    /// when the batch has exported: a historical export raises the same few for almost every sample. When any call or
    /// `receive` throws, the batch fails, and its warnings are logged by its redelivery.
    func exportBatch(
        _ samples: some Collection<some HKSample>,
        at instant: Date,
        recordProvider: RecordProvider,
        receive: (PreparedHealthObservationFHIRPayload.Entry) throws -> Void
    ) async throws -> HealthKitBatchExport {
        var refusals: [PreparedHealthObservationFHIRPayload.Refusal] = []
        var warnings = WarningReport()
        var pending: [Record] = []
        var pendingVoltageMeasurements = 0
        var pendingOpenFiles = 0
        // Every sample a pending record exports, an ECG's correlated symptoms included, by its UUID.
        var timeRanges: [UUID: Swift::Range<Date>] = [:]
        func flush() async throws {
            guard !pending.isEmpty else {
                return
            }
            try await export(records: pending, at: instant) { export in
                try Swift::Task.checkCancellation()
                warnings.add(export)
                if let refusal = try Self.deliver(export, timeRange: timeRanges[export.source.uuid], to: receive) {
                    refusals.append(refusal)
                }
            }
            pending.removeAll(keepingCapacity: true)
            timeRanges.removeAll(keepingCapacity: true)
            pendingVoltageMeasurements = 0
            pendingOpenFiles = 0
        }
        for sample in samples {
            try Swift::Task.checkCancellation()
            // Exported before the fetch, so the voltages held never exceed the budget but for one ECG larger than it.
            let voltageMeasurements = recordProvider.voltageMeasurements(for: sample)
            let exceedsVoltageBudget = voltageMeasurements > 0 && pendingVoltageMeasurements + voltageMeasurements > Self.voltageBudget
            if exceedsVoltageBudget || pendingOpenFiles >= Self.openFileBudget {
                try await flush()
            }
            guard let record = try await Self.record(for: sample, from: recordProvider, refusals: &refusals) else {
                continue
            }
            timeRanges[sample.uuid] = sample.sampleTimeRange
            if case let .electrocardiogram(_, voltages: _, symptoms: .samples(symptoms)) = record {
                for symptom in symptoms {
                    timeRanges[symptom.uuid] = symptom.sampleTimeRange
                }
            }
            pending.append(record)
            pendingVoltageMeasurements += voltageMeasurements
            pendingOpenFiles += record.numOpenFiles
        }
        try await flush()
        if !warnings.isEmpty {
            logger.info("Grove exported \(samples.count) HealthKit samples with warnings:\n\(warnings.description)")
        }
        if let throughput {
            // Cumulative for this exporter, which live ingestion and the historical upload share.
            logger.info("\(throughput.description)")
        }
        return HealthKitBatchExport(refusals: refusals, warnings: warnings)
    }
}


extension HealthKitFHIRExporter.Record {
    /// How many files the record keeps open until it is released.
    fileprivate var numOpenFiles: Int {
        if case .clinicalRecord = self { 1 } else { 0 }
    }
}


extension HealthKitFHIRExporter.Record.ElectrocardiogramSymptoms {
    /// An ECG's symptoms as GroveHealthKit fetched them.
    init(_ symptoms: HKElectrocardiogram.CorrelatedSymptoms) {
        self = switch symptoms {
        case .samples(let samples): .samples(samples)
        case .unreadable: .unreadable
        }
    }
}


extension FHIRResource {
    var encodableUnderlyingResource: any Encodable {
        switch self {
        case .r4(let resource):
            resource
        }
    }
}
