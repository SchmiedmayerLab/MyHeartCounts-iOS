//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import CryptoKit
import Foundation
import GroveFHIRContract
import GroveHealthKit
import GroveHealthKitFHIR
import HealthKit
import MyHeartCountsShared
import UniformTypeIdentifiers


/// The files HealthKit stores with clinical records, such as a clinical note's PDF, and how they travel: each as a raw
/// entry of the upload archive that carries its record's Bundle, which references it by its path within that archive.
///
/// The FHIR resource of a record with files travels the same way: the record's document states where the resource is, instead
/// of embedding it. A record without files embeds its resource, as every other record embeds what it states.
///
/// A batch's files are copied into one directory the batch owns, in one subdirectory per record, named by the record's
/// lowercase UUID; each file is named by its SHA-256 and its type's file extension, the name its document states. Every file
/// of a record is carried, whatever its size: a file HealthKit can't hand over fails the batch, which is then delivered
/// again, rather than leave its record without it.
enum ClinicalRecordAttachments {
    enum Failure: Error {
        /// A clinical record reached an export that has no directory to copy its files into, so they would be lost.
        case noAttachmentDirectory
    }

    /// Whether samples of the type `identifier` names are clinical records, whose uploads carry their files.
    static func isClinicalRecordType(_ identifier: String) -> Bool {
        identifier.hasPrefix("HKClinicalTypeIdentifier")
    }

    /// The name of a file within its archive's `documents/` directory: its SHA-256 in lowercase hex, and the file
    /// extension its type prefers, else `bin`. Changed bytes get another name, and the name carries no record identifier.
    static func recordingName(sha256: Data, contentType: UTType) -> String {
        "\(sha256.lowercaseHexString).\(contentType.preferredFilenameExtension ?? "bin")"
    }

    /// The directory within `attachmentDirectory` that holds the files of the record whose sample is `sourceID`.
    static func directory(of sourceID: UUID, in attachmentDirectory: URL) -> URL {
        attachmentDirectory.appending(component: sourceID.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    /// Copies every file HealthKit stores with `record` into the record's directory within `attachmentDirectory`, each
    /// under its ``recordingName(sha256:contentType:)``, and returns them as the record's attachments.
    ///
    /// - throws: Any error copying a file, so the batch fails and is delivered again.
    static func copy(
        of record: HKClinicalRecord,
        from healthStore: HKHealthStore,
        into attachmentDirectory: URL
    ) async throws -> [HealthKitFHIRExporter.Record.ClinicalAttachment] {
        let directory = directory(of: record.uuid, in: attachmentDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let copies = try await record.copyAttachments(from: healthStore, into: directory)
        return try copies.map { copy in
            let name = recordingName(sha256: copy.sha256, contentType: copy.attachment.contentType)
            let named = directory.appending(component: name, directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: named.path) {
                // Equal bytes: another of the record's files already holds them.
                try FileManager.default.removeItem(at: copy.url)
            } else {
                try FileManager.default.moveItem(at: copy.url, to: named)
            }
            return HealthKitFHIRExporter.Record.ClinicalAttachment(
                copy.attachment,
                payload: .sidecar(
                    path: UploadBatchArchive.path(forName: name, in: .documents),
                    byteCount: copy.byteCount,
                    sha1: copy.sha1
                )
            )
        }
    }

    /// What the exporter takes for `record`, whose files ``copy(of:from:into:)`` returned as `attachments`.
    ///
    /// With files, the record's FHIR resource is written beside them, into the record's directory within `attachmentDirectory`,
    /// under its ``recordingName(sha256:contentType:)``: the exported document only states that name, so the resource would be
    /// lost if the archive didn't carry it.
    ///
    /// - throws: `HealthKitConversionError` for a record Grove refuses, and any other error if the resource can't be written,
    ///     so the batch fails and is delivered again.
    static func record(
        of record: HKClinicalRecord,
        attachments: [HealthKitFHIRExporter.Record.ClinicalAttachment],
        in attachmentDirectory: URL
    ) async throws -> HealthKitFHIRExporter.Record {
        guard !attachments.isEmpty else {
            return .sample(record)
        }
        // A record without a resource has no digest either, and is refused below.
        let sha256 = Data(SHA256.hash(data: record.fhirResource?.data ?? Data()))
        let name = recordingName(sha256: sha256, contentType: .json)
        let resource = try await HealthKitRecordingFile.clinicalRecordResource(
            record,
            relativePath: UploadBatchArchive.path(forName: name, in: .documents),
            maximumByteCount: Int(Int32.max) // The most Grove takes; a resource is never left out for its size.
        )
        let directory = directory(of: record.uuid, in: attachmentDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(component: name, directoryHint: .notDirectory)
        // Created anew: a file of the record with this name holds the same bytes.
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer {
            try? file.close()
        }
        try resource.file.readChunks { chunk in
            try file.write(contentsOf: chunk)
        }
        return .clinicalRecord(resource, attachments: attachments)
    }

    /// The files ``copy(of:from:into:)`` and ``record(of:attachments:in:)`` left for the record whose sample is `sourceID`,
    /// ordered by name, as recordings of the archive that carries the record; none for a record without files.
    static func recordings(of sourceID: UUID, in attachmentDirectory: URL) throws -> [UploadBatchArchive.Recording] {
        let directory = directory(of: sourceID, in: attachmentDirectory)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .sorted()
            .map { name in
                UploadBatchArchive.Recording(
                    name: name,
                    in: .documents,
                    fileAt: directory.appending(component: name, directoryHint: .notDirectory)
                )
            }
    }

    /// Exports `samples`, clinical records of the type `sampleType`, with the files HealthKit stores with them, and stages
    /// each Bundle as an ``UploadBatchArchive`` that carries the files its records reference.
    ///
    /// The files live in a directory of the call's own, which is removed once the archives are staged, or the call failed.
    /// The call returns only once every archive is staged, so a batch is acknowledged only once its records and their files
    /// are durably queued for upload.
    ///
    /// - parameter recordProvider: Gives the records of `samples`, and leaves their files in the directory it is passed.
    static func exportAndStage( // swiftlint:disable:this function_parameter_count
        _ samples: some Collection<some HKSample>,
        sampleType: String,
        at instant: Date,
        recordProvider: (_ attachmentDirectory: URL) -> HealthKitFHIRExporter.RecordProvider,
        exporter: HealthKitFHIRExporter,
        stage: (URL) async throws -> Void,
        stageUnreadable: (URL) async throws -> Void
    ) async throws -> HealthKitBatchExport {
        var export = HealthKitBatchExport.empty
        try await HealthUploadBatch.withTemporaryDirectory { attachmentDirectory in
            var records: [HealthUploadBatch.ArchivedRecord] = []
            export = try await exporter.exportBatch(
                samples,
                at: instant,
                recordProvider: recordProvider(attachmentDirectory)
            ) { entry in
                records.append(HealthUploadBatch.ArchivedRecord(
                    record: try entry.exchangeRecord(),
                    recordings: try recordings(of: entry.sourceID, in: attachmentDirectory),
                    timeRange: entry.sampleTimeRange
                ))
            }
            try await HealthUploadBatch.stageArchives(
                records,
                sampleType: sampleType,
                packedAt: instant,
                stage: stage,
                stageUnreadable: stageUnreadable
            )
        }
        return export
    }
}


extension MyHeartCountsStandard {
    /// Uploads one live delivery of clinical records of the type `sampleType`, with the files HealthKit stores with them,
    /// as archives (see ``ClinicalRecordAttachments``), staged for the account `destination` captured.
    static func uploadClinicalRecords(
        _ observations: some Collection<some HealthObservation>,
        sampleType: String,
        at instant: Date,
        destination: FHIRExchangeDestination,
        through dependencies: HealthObservationUploadDependencies
    ) async throws {
        let samples = observations.compactMap { $0 as? HKSample }
        guard samples.count == observations.count else {
            throw HealthObservationUploadError.unsupportedStrategy
        }
        dependencies.logger.notice("Uploading \(samples.count) clinical records of type '\(sampleType)' with their files")
        try destination.validateCurrentAccount()
        let accountDataGeneration = destination.accountDataGeneration
        let exporter = try await dependencies.exporter(accountDataGeneration)
        _ = try await HealthKitExportLog.record(.live, samples: HealthKitExportLog.counts(samples), exporter: exporter) {
            try await ClinicalRecordAttachments.exportAndStage(
                samples,
                sampleType: sampleType,
                at: instant,
                recordProvider: { .healthKit(dependencies.healthKit, attachmentDirectory: $0) },
                exporter: exporter
            ) { url in
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                try await dependencies.stageFile(url, accountDataGeneration)
            } stageUnreadable: { url in
                try Swift::Task.checkCancellation()
                try destination.validateCurrentAccount()
                try await dependencies.stageUnreadableFile(url, accountDataGeneration)
            }
        }
    }
}
