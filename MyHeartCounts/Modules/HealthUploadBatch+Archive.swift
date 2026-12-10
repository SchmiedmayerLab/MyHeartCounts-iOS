//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Algorithms
import Foundation
import GroveFHIRContract
import MyHeartCountsShared


extension HealthUploadBatch {
    /// One record, with what its upload archive carries and sums up beside its Bundle.
    struct ArchivedRecord {
        let record: ExchangeRecord
        /// The files the record's documents reference, which its archive carries beside its Bundle.
        var recordings: [UploadBatchArchive.Recording] = []
        /// The time span the record's sample covers, which the archive's batch info sums up; `nil` if it isn't known, as
        /// for a retraction.
        let timeRange: Range<Date>?
    }

    /// Packs records fresh from the exporter and hands each Bundle to `stage` as an ``UploadBatchArchive``: the Bundle in
    /// `bundle.json`, and every recording its records reference, at the path the records state. One Bundle, unless the
    /// batch is past the packer's caps.
    ///
    /// An archive carries only the recordings of the records its Bundle holds. A record no one-record Bundle can carry
    /// costs only itself, and the batch still completes: it leaves through `stageUnreadable`, alone as its compressed bytes,
    /// or, with recordings, as an archive of its own, so that none of its files is left behind.
    ///
    /// A batch has no size limit, and a parsed Bundle costs several times its bytes, so the records are packed and staged
    /// `recordsPerPass` at a time, by default the packer's record cap. Only one pass's Bundles are alive at once.
    ///
    /// - throws: ``PackingError/recordsOfAnotherSubject(count:)`` when one exporter's records name several subjects; the
    ///     batch then stays unacknowledged.
    static func stageArchives(
        _ records: [ArchivedRecord],
        sampleType: String,
        packedAt: Date,
        recordsPerPass: Int = 2_000,
        makeBundle: MakeBundle = packBundle,
        stage: (URL) async throws -> Void,
        stageUnreadable: (URL) async throws -> Void
    ) async throws {
        for pass in records.chunks(ofCount: recordsPerPass) {
            let entries = pass.map { (rowID: UUID(), archived: $0) }
            let packed = HealthUploadStagingUploader.packChunk(
                entries.map { (rowID: $0.rowID, record: $0.archived.record) },
                kind: .active,
                packedAt: packedAt,
                makeBundle: makeBundle
            )
            HealthUploadIntegrityEvent.report(packed.tally, sampleType: sampleType, to: HealthUploadIntegrityEvent.log)
            guard packed.otherSubject.isEmpty else {
                throw PackingError.recordsOfAnotherSubject(count: packed.otherSubject.count)
            }
            for bundle in packed.bundles {
                try await stageArchive(bundle, of: entries.map(\.archived), sampleType: sampleType, through: stage)
            }
            let failedAlone = Set(packed.failedAlone)
            for entry in entries where failedAlone.contains(entry.rowID) {
                let record = entry.archived.record
                if entry.archived.recordings.isEmpty {
                    let object = try UploadObject.unreadable(record, sampleType: sampleType)
                    try await stageFile(object.contents, filename: object.filename, through: stageUnreadable)
                } else {
                    try await stageArchive(
                        bundle: record.json,
                        holding: [entry.archived],
                        sampleType: sampleType,
                        filename: filename(
                            typePrefix: "unreadable_\(sampleType)",
                            provenanceFullURLs: [record.version.fullURL],
                            fileExtension: "zip"
                        ),
                        through: stageUnreadable
                    )
                }
            }
        }
    }

    /// Writes `bundle` as an ``UploadBatchArchive`` with the recordings of the records it holds, and hands it to `stage`
    /// under the name its Provenances give it.
    ///
    /// - parameter records: Every record the Bundle holds, and possibly others, which the archive leaves out.
    static func stageArchive(
        _ bundle: ExchangeGraph,
        of records: some Sequence<ArchivedRecord>,
        sampleType: String,
        through stage: (URL) async throws -> Void
    ) async throws {
        // A Bundle states each record once; a record the packer took as a duplicate shares its Provenance.
        let provenances = Set(bundle.provenanceFullURLs)
        let members = records
            .filter { provenances.contains($0.record.version.fullURL) }
            .uniqued(on: \.record.version.fullURL)
        try await stageArchive(
            bundle: bundle.json,
            holding: Array(members),
            sampleType: sampleType,
            filename: filename(typePrefix: sampleType, provenanceFullURLs: bundle.provenanceFullURLs, fileExtension: "zip"),
            through: stage
        )
    }

    /// Writes the archive of `bundle` and the recordings of `records`, and hands it to `stage` under `filename`.
    private static func stageArchive(
        bundle: Data,
        holding records: [ArchivedRecord],
        sampleType: String,
        filename: String,
        through stage: (URL) async throws -> Void
    ) async throws {
        var archive = try UploadBatchArchive(source: .healthKit, sampleTypeId: sampleType, device: nil)
        for record in records {
            try archive.addRecord(recordings: record.recordings, timeRange: record.timeRange, sampleCount: 1)
        }
        let finalized = try archive.finalize(bundle: bundle)
        defer {
            // Staging moves the file; this only removes what staging did not take.
            try? FileManager.default.removeItem(at: finalized.url)
        }
        try await withTemporaryDirectory { directory in
            let file = directory.appending(path: filename, directoryHint: .notDirectory)
            try FileManager.default.moveItem(at: finalized.url, to: file)
            try await stage(file)
        }
    }
}
