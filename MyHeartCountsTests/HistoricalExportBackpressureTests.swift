//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
@testable import MyHeartCounts
import Synchronization
import Testing


/// Hands out readings in order, and repeats the last one once the others are used up.
final class SequencedReadings: Sendable {
    private let readings: Mutex<[Int64?]>

    init(_ first: Int64?, _ rest: Int64?...) {
        self.readings = Mutex([first] + rest)
    }

    func next() -> Int64? {
        readings.withLock { readings in
            readings.count > 1 ? readings.removeFirst() : readings[0]
        }
    }
}


/// Records the values handed to it, from any task.
final class Recorded<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])

    var all: [Value] {
        values.withLock { $0 }
    }

    func append(_ value: Value) {
        values.withLock { $0.append(value) }
    }
}


/// The historical export waits while either limit is exceeded, goes ahead once both are clear, and never skips anything.
@Suite
struct HistoricalExportBackpressureTests {
    static let gigabyte: Int64 = 1_000_000_000

    private func backpressure(
        pending: SequencedReadings,
        available: SequencedReadings,
        sleeps: Recorded<Duration> = Recorded()
    ) -> HistoricalExportBackpressure {
        HistoricalExportBackpressure(
            pendingUploadSize: { pending.next() },
            availableCapacity: { available.next() },
            sleep: { sleeps.append($0) }
        )
    }

    @Test
    func goesAheadRightAwayUnderBothLimits() async throws {
        let sleeps = Recorded<Duration>()
        let backpressure = backpressure(
            pending: SequencedReadings(Self.gigabyte - 1),
            available: SequencedReadings(3 * Self.gigabyte),
            sleeps: sleeps
        )

        #expect(await backpressure.reasonToWait() == nil)
        try await backpressure.waitUntilExportMayContinue()
        #expect(sleeps.all.isEmpty)
    }

    @Test
    func waitsWhileTheUploadBacklogIsAtTheCap() async throws {
        let sleeps = Recorded<Duration>()
        let backpressure = backpressure(
            pending: SequencedReadings(Self.gigabyte, 2 * Self.gigabyte, Self.gigabyte - 1),
            available: SequencedReadings(100 * Self.gigabyte),
            sleeps: sleeps
        )

        try await backpressure.waitUntilExportMayContinue()

        #expect(sleeps.all == [.seconds(30), .seconds(30)])
    }

    @Test
    func waitsWhileStorageIsLow() async throws {
        let sleeps = Recorded<Duration>()
        let backpressure = backpressure(
            pending: SequencedReadings(0),
            available: SequencedReadings(100_000_000, 3 * Self.gigabyte - 1, 3 * Self.gigabyte),
            sleeps: sleeps
        )

        try await backpressure.waitUntilExportMayContinue()

        #expect(sleeps.all == [.seconds(30), .seconds(30)])
    }

    @Test
    func eitherLimitAloneHoldsTheExportBack() async {
        let backlogOnly = backpressure(pending: SequencedReadings(2 * Self.gigabyte), available: SequencedReadings(100 * Self.gigabyte))
        let storageOnly = backpressure(pending: SequencedReadings(0), available: SequencedReadings(100_000_000))
        let both = backpressure(pending: SequencedReadings(2 * Self.gigabyte), available: SequencedReadings(100_000_000))

        #expect(await backlogOnly.reasonToWait() == .uploadBacklog(bytes: 2 * Self.gigabyte))
        #expect(await storageOnly.reasonToWait() == .lowStorage(availableBytes: 100_000_000))
        #expect(await both.reasonToWait() != nil)
    }

    @Test
    func waitsUntilBothLimitsAreClear() async throws {
        let sleeps = Recorded<Duration>()
        // The backlog clears after the first check, the storage only after the second one.
        let backpressure = backpressure(
            pending: SequencedReadings(2 * Self.gigabyte, 0),
            available: SequencedReadings(100_000_000, 100 * Self.gigabyte),
            sleeps: sleeps
        )

        try await backpressure.waitUntilExportMayContinue()

        #expect(sleeps.all.count == 2)
    }

    @Test
    func unreadableValuesNeverHoldTheExportBack() async throws {
        let sleeps = Recorded<Duration>()
        let backpressure = backpressure(pending: SequencedReadings(nil), available: SequencedReadings(nil), sleeps: sleeps)

        try await backpressure.waitUntilExportMayContinue()

        #expect(sleeps.all.isEmpty)
    }

    @Test
    func cancellingTheWaitThrowsCancellationError() async {
        let backpressure = HistoricalExportBackpressure(
            pendingUploadSize: { 2 * Self.gigabyte },
            availableCapacity: { 100 * Self.gigabyte }
        )
        let wait = Swift::Task {
            try await backpressure.waitUntilExportMayContinue()
        }
        wait.cancel()

        await #expect(throws: CancellationError.self) {
            try await wait.value
        }
    }

    @Test
    func readsTheAvailableCapacityOfTheVolume() throws {
        let capacity = try #require(HistoricalExportBackpressure.availableCapacity(ofVolumeAt: .temporaryDirectory))
        #expect(capacity > 0)
    }
}
