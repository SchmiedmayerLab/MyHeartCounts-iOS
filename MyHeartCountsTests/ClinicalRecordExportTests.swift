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
import GroveHealthKitFHIR
import HealthKit
import ModelsR4
@testable import MyHeartCounts
import MyHeartCountsShared
import Synchronization
import Testing


/// Clinical records from the export to the archive: the FHIR resource of a record with files leaves as a file beside them, and
/// every other record embeds it.
@Suite
struct ClinicalRecordExportTests {
    /// What exporting and staging clinical records produced.
    private struct Exported {
        let archives: [UploadBatchArchive.Reader]
        let refusedSamples: [UUID]

        /// The attachment of every document the archives' Bundles state, with the archive that states it.
        var attachments: [(archive: UploadBatchArchive.Reader, attachment: ModelsR4.Attachment)] {
            get throws {
                try archives.flatMap { archive in
                    try JSONDecoder().decode(ModelsR4.Bundle.self, from: archive.bundle()).entry?
                        .compactMap { $0.resource?.get(if: DocumentReference.self) }
                        .flatMap(\.content)
                        .map { (archive, $0.attachment) } ?? []
                }
            }
        }
    }

    /// The FHIR resource of the clinical record at `index`, distinct from every other.
    private static func resource(_ index: Int) -> Data {
        Data(#"{"resourceType":"DocumentReference","id":"note-\#(index)","status":"current"}"#.utf8)
    }

    /// The PDF of the clinical record at `index`, distinct from every other.
    private static func pdf(_ index: Int) -> Data {
        Data("%PDF \(index)".utf8)
    }

    /// A clinical note as HealthKit stores it.
    ///
    /// HealthKit has no initializer for one, so this writes what the exporter reads into an empty instance.
    private static func clinicalNote(_ index: Int, resource: Data) throws -> HKClinicalRecord {
        func instance<Object: NSObject>(of type: Object.Type, _ values: [String: Any]) throws -> Object {
            let object = try #require(class_createInstance(type, 0) as? Object)
            for (key, value) in values {
                try #require(class_getInstanceVariable(type, "_\(key)") != nil, "\(type) has no '\(key)'")
                object.setValue(value, forKey: key)
            }
            return object
        }
        let date = ExchangeHarness.start.addingTimeInterval(TimeInterval(index)).timeIntervalSinceReferenceDate
        return try instance(of: HKClinicalRecord.self, [
            "UUID": UUID(),
            "sampleType": HKClinicalType(.clinicalNoteRecord),
            "startTimestamp": date,
            "endTimestamp": date,
            "sourceRevision": HKSourceRevision(
                source: try instance(of: HKSource.self, ["name": "Health Records", "bundleIdentifier": "com.apple.healthrecords"]),
                version: "1",
                productType: nil,
                operatingSystemVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
            ),
            "FHIRResource": try instance(of: HKFHIRResource.self, ["data": resource, "FHIRVersion": HKFHIRVersion.primaryR4()])
        ])
    }

    /// Exports and stages `records`, handing each of `files`, by its record's UUID, to the exporter as HealthKit's would be.
    private static func export(_ records: [HKClinicalRecord], files: [UUID: Data]) async throws -> Exported {
        let staged = Mutex<[Data]>([])
        let export = try await ClinicalRecordAttachments.exportAndStage(
            records,
            sampleType: HKClinicalTypeIdentifier.clinicalNoteRecord.rawValue,
            at: ExchangeHarness.start,
            recordProvider: { attachmentDirectory in
                ._custom(getNumVoltages: { _ in 0 }, getRecord: { sample in
                    let record = try #require(sample as? HKClinicalRecord)
                    return try await ClinicalRecordAttachments.record(
                        of: record,
                        attachments: try files[record.uuid].map { [try attachment($0, of: record, in: attachmentDirectory)] } ?? [],
                        in: attachmentDirectory
                    )
                })
            },
            exporter: try ExchangeHarness().exporter(),
            stage: { url in
                let contents = try Data(contentsOf: url)
                staged.withLock { $0.append(contents) }
            },
            stageUnreadable: { url in
                Issue.record("Unexpected unreadable object \(url.lastPathComponent)")
            }
        )
        return Exported(
            archives: try staged.withLock { $0 }.map { try UploadBatchArchive.Reader($0) },
            refusedSamples: export.refusals.map(\.sourceID)
        )
    }

    /// `contents` as a PDF of `record`, left where ``ClinicalRecordAttachments/copy(of:from:into:)`` leaves it.
    private static func attachment(
        _ contents: Data,
        of record: HKClinicalRecord,
        in attachmentDirectory: URL
    ) throws -> HealthKitFHIRExporter.Record.ClinicalAttachment {
        let name = ClinicalRecordAttachments.recordingName(sha256: Data(SHA256.hash(data: contents)), contentType: .pdf)
        let directory = ClinicalRecordAttachments.directory(of: record.uuid, in: attachmentDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try contents.write(to: directory.appending(component: name))
        return HealthKitFHIRExporter.Record.ClinicalAttachment(
            identifier: UUID(),
            name: "Note.pdf",
            contentType: .pdf,
            creationDate: ExchangeHarness.start,
            payload: .sidecar(
                path: UploadBatchArchive.path(forName: name, in: .documents),
                byteCount: contents.count,
                sha1: Data(Insecure.SHA1.hash(data: contents))
            )
        )
    }

    /// The document of a record with files only states where the record's FHIR resource is, so the archive must carry the
    /// resource there, unchanged, beside the files; also for more records than one exporter call takes.
    @Test(arguments: [1, HealthKitFHIRExporter.openFileBudget + 1])
    func anArchiveCarriesTheResourceOfARecordWithFiles(count: Int) async throws {
        let records = try (0..<count).map { try Self.clinicalNote($0, resource: Self.resource($0)) }
        let files = Dictionary(uniqueKeysWithValues: records.enumerated().map { ($1.uuid, Self.pdf($0)) })
        let exported = try await Self.export(records, files: files)
        #expect(exported.refusedSamples.isEmpty)
        #expect(exported.archives.map(\.info.numRecords).reduce(0, +) == count)
        var carried: Set<Data> = []
        for (archive, attachment) in try exported.attachments {
            #expect(attachment.data == nil)
            let path = try #require(attachment.url?.value?.url.absoluteString)
            #expect(archive.recordingPaths.contains(path))
            let contents = try archive.recording(at: path)
            #expect(attachment.size?.value?.integer == Int32(contents.count))
            #expect(attachment.hash?.value?.dataString == Data(Insecure.SHA1.hash(data: contents)).base64EncodedString())
            carried.insert(contents)
        }
        #expect(carried == Set((0..<count).flatMap { [Self.resource($0), Self.pdf($0)] }))
        #expect(exported.archives.flatMap(\.recordingPaths).count == 2 * count)
    }

    /// A record without files embeds its FHIR resource, so its archive carries nothing but the Bundle.
    @Test
    func aRecordWithoutFilesEmbedsItsResource() async throws {
        let exported = try await Self.export([try Self.clinicalNote(0, resource: Self.resource(0))], files: [:])
        #expect(exported.refusedSamples.isEmpty)
        let attachments = try exported.attachments.map(\.attachment)
        #expect(attachments.map { $0.data?.value?.dataString } == [Self.resource(0).base64EncodedString()])
        #expect(attachments.allSatisfy { $0.url == nil })
        #expect(exported.archives.map(\.recordingPaths) == [[]])
    }

    /// A record whose FHIR resource Grove refuses costs only itself, also when it has files: failing the batch would have
    /// HealthKit deliver the same record again and again, and never a newer one.
    @Test
    func aRefusedRecordWithFilesCostsOnlyItself() async throws {
        let refused = try Self.clinicalNote(0, resource: Data("[]".utf8))
        let valid = try Self.clinicalNote(1, resource: Self.resource(1))
        let exported = try await Self.export([refused, valid], files: [refused.uuid: Self.pdf(0), valid.uuid: Self.pdf(1)])
        #expect(exported.refusedSamples == [refused.uuid])
        #expect(exported.archives.map(\.info.numRecords) == [1])
        #expect(exported.archives.flatMap(\.recordingPaths).count == 2)
    }
}
