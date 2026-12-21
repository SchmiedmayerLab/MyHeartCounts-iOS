//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveFHIRContract
import GroveSensorKit
import GroveSensorKitFHIR
import SensorKit


extension SRPhotoplethysmogramSample {
    struct UploadStrategy: MHCSensorSampleUploadStrategy {
        typealias Sample = SRPhotoplethysmogramSample

        func upload(
            _ samples: consuming some RandomAccessCollection<Sample.SafeRepresentation> & Sendable,
            publication: SensorKitBatchPublication,
            for sensor: Sensor<SRPhotoplethysmogramSample>,
            activity: SensorKitDataFetcher.InProgressActivity
        ) async throws {
            let ppgSamples = Array(samples)
            guard !ppgSamples.isEmpty else {
                return
            }
            // A batch Grove can't encode is skipped as a whole.
            let parts = try SensorKitRecordRefusal.preparing(record: 0, of: sensor, in: publication) {
                try Self.parts(of: SensorKitPPGRecording(samples: ppgSamples))
            }
            guard let parts else {
                return
            }
            let uploads = Self.uploads(of: parts) { ppgSamples[$0].coveredTimeRange }
            try await publish(uploads, for: sensor, publication: publication, activity: activity)
        }
    }
}


extension SRPhotoplethysmogramSample.UploadStrategy {
    /// Some consecutive samples of a batch, encoded as a recording of their own.
    struct Part {
        /// The samples' positions in the batch.
        let samples: Range<Int>
        let prepared: SensorKitPreparedPPGRecording
    }

    /// `recording`, the whole batch, as recordings of at most `maximumByteCount` bytes: Grove refuses a larger one, and the
    /// batch would be lost.
    ///
    /// That is one recording, unless it is too large; it is then halved until every part fits. The same batch always splits
    /// the same way, so a redelivery repeats every record.
    static func parts(
        of recording: SensorKitPPGRecording,
        maximumByteCount: Int = RegisteredRecordingFormat.maximumDecodedPayloadByteCount
    ) throws -> [Part] {
        func parts(of samples: Range<Int>) throws -> [Part] {
            let prepared = try SensorKitPPGRecording(records: Array(recording.records[samples])).prepared()
            guard prepared.data.count > maximumByteCount, samples.count > 1 else {
                return [Part(samples: samples, prepared: prepared)]
            }
            let middle = samples.lowerBound + samples.count / 2
            return try parts(of: samples.lowerBound..<middle) + parts(of: middle..<samples.upperBound)
        }
        return try parts(of: recording.records.indices)
    }

    /// One record for each of `parts`, whose samples cover the time span `timeRange` gives.
    static func uploads(of parts: [Part], timeRange: (Range<Int>) -> Range<Date>?) -> [SensorKitRecordUpload] {
        parts.enumerated().compactMap { ordinal, part in
            // Only a part without samples has no time span, and there is none.
            guard let timeRange = timeRange(part.samples) else {
                return nil
            }
            return SensorKitRecordUpload(
                ordinal: ordinal,
                sampleCount: part.samples.count,
                timeRange: timeRange,
                sidecar: SensorKitUploadSidecar(data: part.prepared.data, fileExtension: "mhcPPG2"),
                retryEvidence: part.prepared.retryEvidence
            ) { sourceRecordID, title, sidecarPath in
                guard let sidecarPath else {
                    throw SensorKitRecordError.missingProviderValue("photoplethysmogram.location")
                }
                return try part.prepared.sensorKitRecord(
                    sourceRecordID: sourceRecordID,
                    title: title,
                    location: .sidecar(path: sidecarPath),
                    admission: .callerAuthorizedOpaquePayload
                )
            }
        }
    }
}


extension SRPhotoplethysmogramSample: @retroactive Identifiable {
    public var id: UUID {
        var hasher = SensorKitSampleIDHasher()
        hasher.combine(startDate)
        hasher.combine(nanosecondsSinceStart)
        hasher.combine(usage.count)
        hasher.combine(opticalSamples.count)
        hasher.combine(accelerometerSamples.count)
        hasher.combine(temperature?.value)
        return hasher.finalize()
    }
}
