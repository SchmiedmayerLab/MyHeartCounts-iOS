//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveSensorKit
import GroveSensorKitFHIR
@testable import MyHeartCounts
import MyHeartCountsShared
import SensorKit
import Testing


/// A PPG batch is one recording, unless that is larger than Grove takes: it then leaves as several, so that none of its
/// samples is lost.
@Suite
struct PPGFHIRExchangeTests {
    private typealias Strategy = SRPhotoplethysmogramSample.UploadStrategy

    private static let records = (0..<7).map { index in
        SensorKitPPGRecording.Record(
            startDate: SensorKitPublicationHarness.start.addingTimeInterval(TimeInterval(index)),
            nanosecondsSinceStart: 0,
            temperature: 30 + Double(index),
            usage: ["ForegroundHeartRate"],
            opticalSamples: [],
            accelerometerSamples: []
        )
    }

    private let harness = SensorKitPublicationHarness(sensor: Sensor.ppg, sequence: 41)

    /// The size of a recording of the first `count` records.
    private static func byteCount(ofRecords count: Int) throws -> Int {
        try SensorKitPPGRecording(records: Array(records.prefix(count))).encoded().count
    }

    private static func parts(maximumByteCount: Int) throws -> [Strategy.Part] {
        try Strategy.parts(of: SensorKitPPGRecording(records: records), maximumByteCount: maximumByteCount)
    }

    @Test
    func aBatchWithinTheLimitIsOneRecording() throws {
        let recording = SensorKitPPGRecording(records: Self.records)
        for parts in [try Strategy.parts(of: recording), try Self.parts(maximumByteCount: Self.byteCount(ofRecords: 7))] {
            #expect(parts.map(\.samples) == [0..<7])
            #expect(parts.map(\.prepared.data) == [try recording.encoded()])
        }
    }

    @Test
    func aBatchOverTheLimitSplitsInOrder() throws {
        let maximumByteCount = try Self.byteCount(ofRecords: 2)
        let parts = try Self.parts(maximumByteCount: maximumByteCount)
        #expect(parts.map(\.samples) == [0..<1, 1..<3, 3..<5, 5..<7])
        #expect(parts.allSatisfy { $0.prepared.data.count <= maximumByteCount })
        #expect(try parts.flatMap { try SensorKitPPGRecording(data: $0.prepared.data).records } == Self.records)
        #expect(try Self.parts(maximumByteCount: maximumByteCount).map(\.prepared.data) == parts.map(\.prepared.data))
    }

    /// The recordings of a split batch travel in the batch's one archive, each referenced by a record of its own.
    @Test
    func aSplitBatchUploadsEveryRecordingInOneArchive() async throws {
        let parts = try Self.parts(maximumByteCount: try Self.byteCount(ofRecords: 2))
        let uploads = RecordedSensorKitUploads()
        try await Strategy().publish(
            Strategy.uploads(of: parts) { samples in
                Self.records[samples.lowerBound].startDate..<Self.records[samples.upperBound - 1].startDate
            },
            for: Sensor.ppg,
            publication: harness.publication(uploads: uploads),
            activity: SensorKitDataFetcher.InProgressActivity(sensor: Sensor.ppg)
        )
        let archive = try #require(try uploads.archives.first)
        #expect(uploads.all.count == 1)
        #expect(archive.info.numRecords == parts.count)
        #expect(archive.info.numSamples == Self.records.count)
        #expect(archive.info.startDate == Self.records.first?.startDate)
        #expect(archive.info.endDate == Self.records.last?.startDate)
        #expect(Set(try uploads.recordings.values) == Set(parts.map(\.prepared.data)))
        #expect(try uploads.records.count == parts.count)
    }
}
