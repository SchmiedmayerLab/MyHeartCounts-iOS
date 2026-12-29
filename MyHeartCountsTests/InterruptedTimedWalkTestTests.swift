//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FirebaseFirestore
import Foundation
import GroveStudyDefinition
@testable import MyHeartCounts
import OSLog
import Testing


/// Timed walk/run tests during which the app was closed.
@Suite
struct InterruptedTimedWalkTestTests {
    private static let day: TimeInterval = 24 * 60 * 60

    private let start = Date(timeIntervalSince1970: 1_788_000_000)

    private var test: TimedWalkingTestResult {
        TimedWalkingTestResult(
            id: UUID(uuidString: "6E0C8B4B-3E3C-4B0E-8E57-0C1C5B7B7B11")!, // swiftlint:disable:this force_unwrapping
            test: .sixMinuteWalkTest,
            startDate: start,
            endDate: start.addingTimeInterval(360),
            numberOfSteps: 0,
            distanceCovered: 0
        )
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    @Test
    func aTestIsOngoingUntilItsEndDate() {
        #expect(TimedWalkingTest.InterruptedTest(test, at: start.addingTimeInterval(60)) == .ongoing(test))
        #expect(TimedWalkingTest.InterruptedTest(test, at: start.addingTimeInterval(359)) == .ongoing(test))
        #expect(TimedWalkingTest.InterruptedTest(test, at: start.addingTimeInterval(360)) == .ended(test))
    }

    /// The pedometer only keeps 7 days of data, so there's no result for an older test.
    @Test
    func aTestCanBeCompletedForSevenDays() {
        #expect(TimedWalkingTest.InterruptedTest(test, at: start.addingTimeInterval(7 * Self.day - 1)) == .ended(test))
        #expect(TimedWalkingTest.InterruptedTest(test, at: start.addingTimeInterval(7 * Self.day)) == nil)
    }

    @Test
    func anOngoingTestOnlyRunsForTheTimeLeft() {
        #expect(test.remainingDuration(at: start) == .seconds(360))
        #expect(test.remainingDuration(at: start.addingTimeInterval(100)) == .seconds(260))
        #expect(test.remainingDuration(at: start.addingTimeInterval(400)) == .zero)
    }

    @Test
    func aTestCompletesTasksDueFromTheDayOfTheTestOn() throws {
        let testDay = calendar.startOfDay(for: start)
        #expect(completesTask(dueAt: testDay))
        #expect(completesTask(dueAt: testDay.addingTimeInterval(7 * Self.day)))
        // the next walk test task, which is scheduled two weeks after a completed one
        #expect(!completesTask(dueAt: testDay.addingTimeInterval(14 * Self.day + 6 * 60 * 60)))
    }

    /// The app keeps showing a one-off task until it's completed, but an earlier occurrence of a repeating task is a missed one.
    @Test
    func aTestCompletesAnOverdueTaskUnlessItRepeats() {
        let threeDaysEarlier = start.addingTimeInterval(-3 * Self.day)
        #expect(completesTask(dueAt: threeDaysEarlier))
        #expect(!completesTask(dueAt: threeDaysEarlier, isRepeating: true))
        #expect(completesTask(dueAt: start, isRepeating: true))
    }

    /// Without a connection, Firestore never reports a batch as committed. The upload mustn't wait for that, as the test would never finish.
    @Test
    @MainActor
    func uploadIsQueuedWhileOffline() async throws {
        try await withQueryTestFirestore { firestore in
            let document = firestore.document("users/participant/HealthObservations_walkTest/offline")
            let batch = firestore.batch()
            batch.setData(["status": "final"], forDocument: document)

            await MyHeartCountsStandard.enqueue(
                batch,
                writingTo: [document],
                logger: Logger(subsystem: "edu.stanford.MyHeartCounts.unitTests", category: "WalkTest")
            )

            let snapshot = try await document.getDocument(source: .cache)
            #expect(snapshot.data()?["status"] as? String == "final")
            #expect(snapshot.metadata.hasPendingWrites)
        }
    }

    private func completesTask(dueAt dueDate: Date, isRepeating: Bool = false) -> Bool {
        PerformTask.timedWalkTest(startedAt: start, completesTaskDueAt: dueDate, isRepeating: isRepeating, calendar: calendar)
    }
}
