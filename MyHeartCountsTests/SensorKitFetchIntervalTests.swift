//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
@testable import MyHeartCounts
import Testing


struct SensorKitFetchIntervalTests {
    struct TestCase: Sendable {
        /// How long ago the last complete fetch ended; `nil` if there wasn't one, e.g. because every fetch so far was interrupted.
        let age: TimeInterval?
        let minimumInterval: TimeInterval
        let expected: Bool
    }

    @Test(arguments: [
        TestCase(age: nil, minimumInterval: TimeConstants.hour * 12, expected: true),
        TestCase(age: 0, minimumInterval: TimeConstants.hour * 12, expected: false),
        TestCase(age: TimeConstants.hour * 11, minimumInterval: TimeConstants.hour * 12, expected: false),
        TestCase(age: TimeConstants.hour * 12, minimumInterval: TimeConstants.hour * 12, expected: true),
        TestCase(age: -TimeConstants.hour, minimumInterval: TimeConstants.hour * 12, expected: true),
        TestCase(age: 0, minimumInterval: 0, expected: true)
    ])
    func shouldFetchAtLaunch(testCase: TestCase) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let shouldFetch = SensorKitDataFetcher.shouldFetchAtLaunch(
            lastCompleteFetch: testCase.age.map { now.addingTimeInterval(-$0) },
            now: now,
            minimumInterval: testCase.minimumInterval
        )

        #expect(shouldFetch == testCase.expected)
    }
}
