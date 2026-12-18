//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveFoundation


extension SensorKitDataFetcher {
    /// Whether an app launch should fetch SensorKit data, based on the last fetch that drained every sensor.
    ///
    /// Every fetch publishes new archives, and right after a complete fetch there is next to nothing to collect, since SensorKit holds back new data
    /// for 24 hours. Only a complete fetch counts: SensorKit gives access to just 7 days of data, so the next launch has to continue an interrupted one.
    ///
    /// - parameter lastCompleteFetch: When the last complete fetch ended. A date in the future, i.e. a clock that has since been set back, is ignored.
    static func shouldFetchAtLaunch(lastCompleteFetch: Date?, now: Date, minimumInterval: TimeInterval) -> Bool {
        guard let lastCompleteFetch else {
            return true
        }
        let elapsed = now.timeIntervalSince(lastCompleteFetch)
        return elapsed < 0 || elapsed >= minimumInterval
    }
}


extension LocalPreferenceKeys {
    /// The last time a SensorKit fetch completed without error for every sensor, including a limited fetch that left a backlog behind.
    static let lastSensorKitFetch = LocalPreferenceKey<Date?>("lastSensorKitFetch")
    /// The last time a SensorKit fetch drained every sensor.
    static let lastCompleteSensorKitFetch = LocalPreferenceKey<Date?>("lastCompleteSensorKitFetch")
}
