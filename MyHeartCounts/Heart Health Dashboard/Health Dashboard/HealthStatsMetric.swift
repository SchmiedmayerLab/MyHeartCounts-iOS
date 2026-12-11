//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

// swiftlint:disable file_types_order

import Foundation
import GroveHealthKit
import HealthKit


/// A metric for which the server-side stats documents exist (at `users/{uid}/stats/{metricId}/months/{yyyy-MM}`),
/// and which maps onto a quantity sample type used by the dashboard or participation statistics: a HealthKit type, or
/// one of MHC's custom types (LDL cholesterol and HbA1c, which only the server writes).
///
/// See `docs/StatsQueries.md` and `docs/ParticipationStats.md` for the query API and participation metrics;
/// the write side lives in ``HealthKitStatsCalculator``.
///
/// Sleep, blood pressure, workouts, and ECGs use dedicated stats requests rather than the quantity-sample pipeline.
struct HealthStatsMetric: Hashable, Sendable {
    static let steps = Self(id: .steps, sampleType: .stepCount)
    static let exerciseTime = Self(id: .exerciseTime, sampleType: .appleExerciseTime)
    static let activeEnergy = Self(id: .activeEnergy, sampleType: .activeEnergyBurned)
    static let walkingRunningDistance = Self(id: .walkingRunningDistance, sampleType: .distanceWalkingRunning)
    static let flightsClimbed = Self(id: .flightsClimbed, sampleType: .flightsClimbed)
    static let heartRate = Self(id: .heartRate, sampleType: .heartRate)
    static let restingHeartRate = Self(id: .restingHeartRate, sampleType: .restingHeartRate)
    static let weight = Self(id: .weight, sampleType: .bodyMass)
    static let height = Self(id: .height, sampleType: .height)
    static let bmi = Self(id: .bmi, sampleType: .bodyMassIndex)
    /// Hourly aggregates of continuous glucose monitors' blood glucose readings (all other readings are ``BloodGlucoseStatsSample``s).
    ///
    /// Not in ``all``: it covers only some of the blood glucose sample type's readings.
    static let bloodGlucoseHourly = Self(id: .bloodGlucoseHourly, sampleType: .bloodGlucose)
    /// LDL cholesterol, in mg/dL.
    static let ldlCholesterol = Self(id: .ldlCholesterol, sampleType: .custom(.bloodLipids))
    /// HbA1c, in NGSP percentage points (see ``CustomQuantitySampleType/hbA1c``).
    static let hbA1c = Self(id: .hbA1c, sampleType: .custom(.hbA1c))
    
    /// The metrics of HealthKit quantity types.
    static let all: [Self] = [
        .steps, .exerciseTime, .activeEnergy, .walkingRunningDistance, .flightsClimbed,
        .heartRate, .restingHeartRate, .weight, .height, .bmi
    ]
    
    /// The metrics of MHC's custom quantity types.
    static let allCustom: [Self] = [.ldlCholesterol, .hbA1c]
    
    /// The metric's well-known identifier, as used in the stats document paths and the documents' `metric` field.
    let id: HealthKitStatsCalculator.MetricID
    /// The quantity sample type this metric corresponds to.
    let sampleType: MHCQuantitySampleType
    
    private init(id: HealthKitStatsCalculator.MetricID, sampleType: SampleType<HKQuantitySample>) {
        self.init(id: id, sampleType: .healthKit(sampleType))
    }
    
    private init(id: HealthKitStatsCalculator.MetricID, sampleType: MHCQuantitySampleType) {
        self.id = id
        self.sampleType = sampleType
    }
    
    /// The metric corresponding to a HealthKit quantity sample type, if one exists.
    init?(_ sampleType: SampleType<HKQuantitySample>) {
        if let metric = Self.all.first(where: { $0.sampleType == .healthKit(sampleType) }) {
            self = metric
        } else {
            return nil
        }
    }
    
    /// The metric corresponding to one of MHC's custom quantity sample types, if one exists.
    ///
    /// The other custom types' values (diet, mental wellbeing, and nicotine exposure scores) are in `HealthObservations_*` documents.
    init?(_ sampleType: CustomQuantitySampleType) {
        if let metric = Self.allCustom.first(where: { $0.sampleType == .custom(sampleType) }) {
            self = metric
        } else {
            return nil
        }
    }
}


/// A single sleep session from the `sleep` metric's stats documents.
struct SleepSessionStatsSample: Hashable, Sendable {
    /// the session's bounds
    let timeRange: Range<Date>
    /// the time spent asleep during the session, in hours
    let hoursAsleep: Double
}


/// A single blood glucose reading from the `blood-glucose` metric's stats documents.
///
/// These are all readings but those of continuous glucose monitors, which the `blood-glucose-hourly` metric holds as hourly aggregates.
struct BloodGlucoseStatsSample: Hashable, Sendable {
    let date: Date
    /// The reading, in mg/dL.
    let value: Double
    /// When the reading was taken, relative to a meal; `nil` if unspecified.
    let mealTime: StatsDocument.BloodGlucose.MealTime?
    let isUserEntered: Bool
    
    var timeRange: Range<Date> {
        date..<date
    }
}


/// A single blood pressure reading from the `blood-pressure` metric's stats documents.
struct BloodPressureStatsSample: Hashable, Sendable {
    let date: Date
    let systolic: Double
    let diastolic: Double
    
    var timeRange: Range<Date> {
        date..<date
    }
}
