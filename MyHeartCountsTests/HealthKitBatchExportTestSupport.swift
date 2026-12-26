//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveFHIRContract
import GroveFoundation
@testable import GroveHealthKit
import GroveTesting
import HealthKit
import ModelsR4
@testable import MyHeartCounts
import MyHeartCountsShared
import OSLog
import Synchronization
import Testing

// The batch-export tests' shared fixtures intentionally live in one file.
// swiftlint:disable file_types_order

/// A standard that takes no deliveries, so a test resolves staging's HealthKit dependency.
actor BatchExportTestStandard: Standard, HealthKitConstraint {
    func handleNewSamples<Sample>(
        _ addedSamples: some Collection<Sample> & Sendable,
        ofType sampleType: SampleType<Sample>
    ) async throws -> HealthKitAnchorCommitAction? { nil }

    func handleDeletedObjects<Sample>(
        _ deletedObjects: some Collection<HKDeletedObject> & Sendable,
        ofType sampleType: SampleType<Sample>,
        deletedAfter: Date?
    ) async throws -> HealthKitAnchorCommitAction? { nil }
}


extension HealthUploadStaging {
    /// The identity this staging exports under.
    var stateStore: FHIRExchangeStateStore {
        get throws {
            try #require(testing).stateStore
        }
    }

    /// Staging attributed to the harness's participant, with its HealthKit dependency resolved, stating the default test
    /// facts, as ``ExchangeHarness`` does.
    static func resolvedForTesting(
        persistence: Persistence = .inMemory,
        autoElideUploadsWhenInsertingDeletions: Bool = true
    ) async throws -> HealthUploadStaging {
        let staging = HealthUploadStaging.forTesting(
            persistence: persistence,
            autoElideUploadsWhenInsertingDeletions: autoElideUploadsWhenInsertingDeletions,
            subject: try ExchangeHarness.subject,
            facts: try .testing()
        )
        await withDependencyResolution(standard: BatchExportTestStandard()) {
            staging
            HealthKit()
        }
        return staging
    }

    /// Staging as production builds it, over `holder`: without testing overrides, every exporter and subject is the holder's.
    static func staging(over holder: HealthKitExporterHolder) async -> HealthUploadStaging {
        let staging = HealthUploadStaging(persistence: .inMemory)
        await withDependencyResolution(standard: BatchExportTestStandard()) {
            holder
            staging
            HealthKit()
        }
        return staging
    }

    /// Removes every staged sample row, returning each row's decompressed FHIR JSON by sample.
    func drainStagedSamples() throws -> [UUID: Data] {
        var staged: [UUID: Data] = [:]
        while let chunk = try fetchNextDrainChunk(of: PendingSampleRecord.self, before: .distantFuture, limit: 10_000) {
            for row in chunk.rows {
                staged[row.sampleId] = try row.fhirJson.decompressed(using: Zstd.self)
            }
            try remove(chunk)
        }
        return staged
    }
}


/// What the upload files a test staged hold (see ``stagedPayload(named:contents:)``), in the order they were staged.
final class StagedUploadFiles: Sendable {
    private struct File {
        let name: String
        let json: Data
        /// The batch info of an upload archive; `nil` for any other object.
        let batchInfo: UploadBatchArchive.BatchInfo?
    }

    private let files = Mutex<[File]>([])

    var all: [Data] {
        files.withLock { $0.map(\.json) }
    }

    /// The batch info of each staged upload archive, in staging order.
    var batchInfos: [UploadBatchArchive.BatchInfo] {
        files.withLock { $0.compactMap(\.batchInfo) }
    }

    /// The file names, as the upload's object names state them.
    var names: [String] {
        files.withLock { $0.map(\.name) }
    }

    /// The records of the staged Bundles of active records, in staging order and, within a Bundle, in entry order.
    var records: [ExchangeRecord] {
        get throws {
            try all.flatMap { try packedRecords(in: $0) }
        }
    }

    /// Stages `file` as the managed upload would: its bytes are kept, and the caller removes the file.
    func stage(_ file: URL) throws {
        let contents = try Data(contentsOf: file)
        let json = try stagedPayload(named: file.lastPathComponent, contents: contents)
        let batchInfo = file.pathExtension == "zip" ? try UploadBatchArchive.Reader(contents).info : nil
        files.withLock { $0.append(File(name: file.lastPathComponent, json: json, batchInfo: batchInfo)) }
    }
}


extension MyHeartCountsStandard.HealthObservationUploadDependencies {
    /// Uploads attributed to the harness's participant: rows go to `staging`, and an upload file's HealthKit samples are
    /// exported from staging's identity store, under its facts, and staged into `files`; a live delivery is accepted as
    /// `acceptsDelivery` decides.
    static func testing(
        staging: HealthUploadStaging,
        files: StagedUploadFiles = StagedUploadFiles(),
        acceptsDelivery: @escaping @Sendable () async throws -> Bool = { true }
    ) -> Self {
        testing(staging: staging, acceptsDelivery: acceptsDelivery) { file, _ in
            try files.stage(file)
        }
    }

    /// ``testing(staging:files:acceptsDelivery:)`` staging each upload file through `stageFile`.
    static func testing(
        staging: HealthUploadStaging,
        acceptsDelivery: @escaping @Sendable () async throws -> Bool = { true },
        stageFile: @escaping @Sendable (_ file: URL, _ accountDataGeneration: Int) async throws -> Void
    ) -> Self {
        Self(
            acceptsHealthKitDelivery: acceptsDelivery,
            subject: {
                try ExchangeHarness.subject
            },
            enrolledStudy: {
                staging.testing?.facts.study
            },
            staging: staging,
            healthKit: HealthKit(),
            exporter: { _ in
                let testing = try #require(staging.testing)
                return try testing.healthKitExporter(subject: testing.subject)
            },
            stageFile: stageFile,
            stageUnreadableFile: { file, _ in
                Issue.record("Unexpected unreadable object \(file.lastPathComponent)")
            },
            logger: Logger(subsystem: "edu.stanford.MyHeartCounts.tests", category: "HealthObservationUpload")
        )
    }
}


// Grove has a public `ConversionFacts` too, so outside MHC's own module the name needs its module selector.
extension MyHeartCounts::ConversionFacts {
    /// MHC's facts for one build, OS version and study revision.
    static func testing(build: String = "100", operatingSystem: String = "26.0", studyRevision: UInt = 1) throws -> Self {
        Self(
            application: try ApplicationDevice(
                name: "My Heart Counts",
                bundleIdentifier: "edu.stanford.MyHeartCounts",
                version: "4.1",
                build: build
            ),
            host: try HostDevice(operatingSystemVersion: operatingSystem),
            study: Study(id: "7C1A5E0F-3B2D-4E6A-9F8B-0D1C2E3F4A5B", revision: studyRevision)
        )
    }
}


/// The record version a one-record Bundle states, such as a staged row's bytes.
func stagedRecordVersion(_ json: Data) throws -> RecordVersion {
    try ExchangeRecord(validating: json).version
}


/// The version every Device in a staged graph states: the converting application's build and the host's OS among them.
func stagedDeviceVersions(_ json: Data) throws -> Set<String> {
    let bundle = try JSONDecoder().decode(ModelsR4.Bundle.self, from: json)
    let devices = bundle.entry?.compactMap { $0.resource?.get(if: Device.self) } ?? []
    return Set(devices.flatMap { $0.version ?? [] }.compactMap { $0.value.value?.string })
}


/// `[`, the elements joined by `,`, and `]`, byte for byte.
func splicedJSONArray(_ elements: [Data]) -> Data {
    var array = Data("[".utf8)
    for (index, element) in elements.enumerated() {
        if index > 0 {
            array.append(contentsOf: Data(",".utf8))
        }
        array.append(element)
    }
    array.append(contentsOf: Data("]".utf8))
    return array
}


/// A heart-rate sample per index, distinct from every other.
func heartRateSample(_ index: Int) -> HKQuantitySample {
    let start = ExchangeHarness.start.addingTimeInterval(TimeInterval(index) * 60)
    return HKQuantitySample(
        type: HKQuantityType(.heartRate),
        quantity: HKQuantity(unit: .count() / .minute(), doubleValue: Double(60 + index)),
        start: start,
        end: start.addingTimeInterval(30)
    )
}


/// Runs `body` with a fresh temporary directory, removed afterwards.
func withTemporaryRoot<R>(_ body: (URL) async throws -> R) async throws -> R {
    let root = URL.temporaryDirectory.appending(path: "HealthKitBatchExportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: root)
    }
    return try await body(root)
}
