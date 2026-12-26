//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Grove
import GroveAccount
import GroveTesting
@testable import MyHeartCounts
import Testing


private final class AccountFeatureFlagsClient: Module {
    /// `Account` only references its service weakly, so this has to keep it alive.
    let service: InMemoryAccountService
    
    @Dependency(Account.self)
    var account
    
    @Dependency(AccountFeatureFlags.self)
    var featureFlags
    
    @MainActor
    init() {
        service = InMemoryAccountService()
    }
}


@Suite
@MainActor
struct AccountFeatureFlagsTests {
    /// Only an explicit "not cleared" sets the flag; participants without a Par-Q+ result count as cleared.
    @Test(arguments: [(nil, false), (true, false), (false, true)] as [(Bool?, Bool)]) // swiftlint:disable:this discouraged_optional_boolean
    func notCleared(parQPlusCleared: Bool?, expected: Bool) { // swiftlint:disable:this discouraged_optional_boolean
        let client = makeClient()
        supplyDetails(parQPlusCleared: parQPlusCleared, to: client)
        #expect(client.featureFlags[.isNotClearedForPhysicalActivity] == expected)
    }
    
    
    /// A new Par-Q+ result takes effect right away, in both directions.
    @Test
    func notClearedFollowsTheAccount() {
        let client = makeClient()
        #expect(!client.featureFlags[.isNotClearedForPhysicalActivity])
        supplyDetails(parQPlusCleared: false, to: client)
        #expect(client.featureFlags[.isNotClearedForPhysicalActivity])
        supplyDetails(parQPlusCleared: true, to: client)
        #expect(!client.featureFlags[.isNotClearedForPhysicalActivity])
    }
    
    
    private func supplyDetails(parQPlusCleared: Bool?, to client: AccountFeatureFlagsClient) { // swiftlint:disable:this discouraged_optional_boolean
        var details = AccountDetails()
        details.accountId = "feature-flags-test"
        details.parQPlusCleared = parQPlusCleared
        client.account.supplyUserDetails(details)
    }
    
    private func makeClient() -> AccountFeatureFlagsClient {
        let client = AccountFeatureFlagsClient()
        withDependencyResolution {
            AccountConfiguration(service: client.service, configuration: .default)
            AccountFeatureFlags()
            client
        }
        return client
    }
}
