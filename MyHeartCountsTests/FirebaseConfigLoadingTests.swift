//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FirebaseCore
import Foundation
@testable import MyHeartCounts
import Testing


@Suite
struct FirebaseConfigLoadingTests {
    /// The study bundle loader reads the config off the main actor, so calls for different regions can overlap.
    @Test
    func concurrentLoadsGetTheirOwnRegion() async throws {
        let regions: [Locale.Region] = [.unitedStates, .unitedKingdom]
        var expectedBuckets: [Locale.Region: String] = [:]
        for region in regions {
            let bucket: String = try #require(try DeferredConfigLoading.firebaseOptions(for: .region(region)).storageBucket)
            expectedBuckets[region] = bucket
        }
        try #require(Set(expectedBuckets.values).count == regions.count)
        try await withThrowingTaskGroup(of: (Locale.Region, String?).self) { group in
            for idx in 0..<200 {
                let region = regions[idx % regions.count]
                group.addTask { @concurrent in
                    (region, try DeferredConfigLoading.firebaseOptions(for: .region(region)).storageBucket)
                }
            }
            for try await (region, bucket) in group {
                #expect(bucket == expectedBuckets[region])
            }
        }
    }
}
