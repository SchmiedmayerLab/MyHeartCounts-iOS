//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveFoundation
import GroveStudyDefinition
import HealthKit


/// The participation history the Stats tab shows while taking screenshots (see ``FeatureFlags/isTakingDemoScreenshots``).
///
/// The Stats tab only counts what happened since the participant enrolled, and the account used for the screenshots enrolls right before
/// they are taken. Enrolling it with an earlier date instead would also fill the Home tab with missed tasks.
///
/// The enrollment, health, and ECG statistics are shown in place of the actual ones. ``DemoSetup`` adds everything else to the account.
@MainActor
enum DemoParticipationStats {
    private static let numDaysSinceEnrollment = 103
    
    static let enrollmentDate = date(daysAgo: numDaysSinceEnrollment, hour: 9)
    
    static let surveyDates = dates(everyNumDays: 6, hour: 10)
    static let articleDates = dates(everyNumDays: 12, hour: 12)
    /// When the participant completed tasks that are neither surveys nor articles.
    static let otherTaskDates = dates(everyNumDays: 10, hour: 17)
    
    static let walkTests: [TimedWalkingTestResult] = [
        walkTest(daysAgo: 99, numberOfSteps: 702, distance: 548),
        walkTest(daysAgo: 71, numberOfSteps: 718, distance: 561),
        walkTest(daysAgo: 40, numberOfSteps: 731, distance: 574),
        walkTest(daysAgo: 12, numberOfSteps: 744, distance: 588)
    ]
    
    static let ecgs: [ElectrocardiogramStatsSample] = [95, 58, 6].map { daysAgo in
        let start = date(daysAgo: daysAgo, hour: 11)
        return ElectrocardiogramStatsSample(id: "demo-\(daysAgo)", date: start, endDate: start.addingTimeInterval(30))
    }
    
    /// The best step day matches the step counts that ``DemoSetup`` adds to HealthKit.
    static let bestStepDay: ParticipationStatsProvider.ParticipationHealthStats.HealthHighlights.Entry<Int> = .init(
        date: date(daysAgo: 10, hour: 0),
        value: 25_198
    )
    
    static let enrollment: ParticipationStatsProvider.EnrollmentStats = {
        let cal = Calendar.current
        let now = Date.now
        return .init(
            enrollmentDate: enrollmentDate,
            numDaysEnrolled: cal.countDistinctDays(from: enrollmentDate, to: now),
            numWeeksEnrolled: cal.countDistinctWeeks(from: enrollmentDate, to: now),
            numMonthsEnrolled: cal.countDistinctMonths(from: enrollmentDate, to: now),
            numYearsEnrolled: cal.countDistinctYears(from: enrollmentDate, to: now)
        )
    }()
    
    static let health = ParticipationStatsProvider.ParticipationHealthStats(
        totalSteps: 812_460,
        totalActiveEnergyKcal: 43_900,
        totalDistanceWalkingRunning: .init(value: 598_000, unit: .meters),
        totalExerciseTime: .init(value: 55.4 * 3600, unit: .seconds),
        totalFlightsClimbed: 874,
        totalHeartbeats: 10_680_000,
        totalSleepTime: .init(value: 710 * 3600, unit: .seconds),
        workoutInfo: .init(numWorkouts: 38, totalDuration: .init(value: 31 * 3600, unit: .seconds)),
        highlights: .init(
            bestDailySteps: bestStepDay,
            longestWorkout: .init(
                date: date(daysAgo: 24, hour: 14),
                activityType: .cycling,
                duration: .init(value: 1.6 * 3600, unit: .seconds)
            ),
            maxHeartRateBPM: 176,
            avgRestingHeartRateBPM: 58
        )
    )
    
    private static func date(daysAgo: Int, hour: Int) -> Date {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }
    
    private static func dates(everyNumDays interval: Int, hour: Int) -> [Date] {
        stride(from: 0, to: numDaysSinceEnrollment, by: interval).map { numDays in
            date(daysAgo: numDaysSinceEnrollment - numDays, hour: hour)
        }
    }
    
    private static func walkTest(daysAgo: Int, numberOfSteps: Int, distance: Double) -> TimedWalkingTestResult {
        let test = TimedWalkingTestConfiguration.sixMinuteWalkTest
        let start = date(daysAgo: daysAgo, hour: 17)
        return TimedWalkingTestResult(
            id: UUID(),
            test: test,
            startDate: start,
            endDate: start.addingTimeInterval(test.duration.timeInterval),
            numberOfSteps: numberOfSteps,
            distanceCovered: distance
        )
    }
}
