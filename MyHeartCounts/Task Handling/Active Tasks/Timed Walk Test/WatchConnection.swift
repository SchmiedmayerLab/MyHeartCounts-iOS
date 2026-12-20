//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveFoundation
import GroveHealthKit
import GroveStudyDefinition
import MyHeartCountsShared
import Synchronization
import WatchConnectivity


/// A Module that runs on the iPhone and handles simple interactions with any connected Apple Watches.
@Observable
@MainActor
final class WatchConnection: NSObject, Module, EnvironmentAccessible, Sendable {
    enum PairingState: String, Sendable {
        /// WatchConnectivity has never told the app whether an Apple Watch is paired.
        case unknown
        case paired
        case notPaired
    }
    
    // swiftlint:disable attributes
    @ObservationIgnored @Dependency(HealthKit.self) private var healthKit
    // swiftlint:enable attributes
    
    /// Indicates whether the user has an Apple Watch paired with their iPhone.
    ///
    /// - Note: This value being true might not necessarily mean that the Apple Watch is actually currently reachable and connected.
    private(set) var userHasWatch = false
    /// Whether the user has an Apple Watch paired with their iPhone, as far as WatchConnectivity has told the app.
    ///
    /// Unlike ``userHasWatch``, this tells "no Apple Watch" apart from "not known yet", and starts out with the state from the previous launch.
    private(set) var pairingState = WatchConnection.lastKnownPairingState
    /// Indicates whether the current app's counterpart Apple Watch app is currently reachable and can receive/send messages.
    private(set) var isWatchAppReachable = false
    /// Indicates whether the current app's counterpart Apple Watch app is currently installed.
    private(set) var isWatchAppInstalled = false
    
    nonisolated(unsafe) private let wcSession: WCSession = .default
    
    func configure() {
        wcSession.delegate = self
        wcSession.activate()
    }
    
    func startWorkoutOnWatch(for test: TimedWalkingTestConfiguration) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .walking
        configuration.locationType = .outdoor
        
        try await healthKit.startWatchApp(toHandle: configuration, timeout: .seconds(2.5))
        wcSession.send(userInfo: [
            .watchShouldEnableWorkout: true,
            .watchWorkoutActivityKind: WatchWorkoutKind(test.kind).rawValue,
            .watchWorkoutDuration: test.duration.timeInterval,
            .watchWorkoutStartDate: Date.now
        ])
    }
    
    // periphery:ignore - API
    func stopWorkoutOnWatch() async throws {
        wcSession.send(userInfo: [.watchShouldEnableWorkout: false])
    }
}


extension WatchWorkoutKind {
    fileprivate init(_ kind: TimedWalkingTestConfiguration.Kind) {
        switch kind {
        case .walking:
            self = .walking
        case .running:
            self = .running
        }
    }
}


extension WatchConnection {
    /// The ``pairingState`` to start out with, until WatchConnectivity tells the app the current one.
    private static var lastKnownPairingState: PairingState {
        FeatureFlags.simulateNoPairedAppleWatch ? .notPaired : LocalPreferencesStore.standard[.lastKnownWatchPairingState]
    }
    
    private func updatePairingState() {
        // while the session isn't activated, e.g. since the user is switching to another Apple Watch, the last known state remains.
        guard wcSession.activationState == .activated, !FeatureFlags.simulateNoPairedAppleWatch else {
            return
        }
        let newValue: PairingState
        if wcSession.isPaired {
            newValue = .paired
        } else {
            #if targetEnvironment(simulator)
            // a simulator usually has no Apple Watch, but ECGs can still be added in its Health app.
            newValue = .unknown
            #else
            newValue = .notPaired
            #endif
        }
        LocalPreferencesStore.standard[.lastKnownWatchPairingState] = newValue
        if pairingState != newValue {
            pairingState = newValue
        }
    }
}


extension LocalPreferenceKeys {
    fileprivate static let lastKnownWatchPairingState = LocalPreferenceKey<WatchConnection.PairingState>(
        "lastKnownWatchPairingState",
        default: .unknown
    )
}


extension WatchConnection: WCSessionDelegate {
    nonisolated private func updateStateRelatedProperties() {
        Task { @MainActor in
            let update = { (selfKeyPath: ReferenceWritableKeyPath<WatchConnection, Bool>, sessionKeyPath: KeyPath<WCSession, Bool>) in
                if self[keyPath: selfKeyPath] != self.wcSession[keyPath: sessionKeyPath] {
                    self[keyPath: selfKeyPath] = self.wcSession[keyPath: sessionKeyPath]
                }
            }
            update(\.userHasWatch, \.isPaired)
            updatePairingState()
            update(\.isWatchAppInstalled, \.isWatchAppInstalled)
            update(\.isWatchAppReachable, \.isReachable)
        }
    }
    
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in
            updateStateRelatedProperties()
        }
    }
    
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        // ...
    }
    
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // ...
    }
    
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            updateStateRelatedProperties()
        }
    }
    
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            updateStateRelatedProperties()
        }
    }
}


extension HealthKit {
    /// Attempts to launch the companion watchOS app, to handle a workout configuration.
    ///
    /// - parameter configuration: The workout configuration the companion app should handle
    /// - parameter timeout: How long the function should wait for the companion app to launch.
    func startWatchApp(toHandle configuration: HKWorkoutConfiguration, timeout: Duration) async throws {
        actor DidResolve {
            private var didResolve = false
            func resolve() -> Bool {
                guard !didResolve else {
                    return false
                }
                didResolve = true
                return true
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let didResolve = DidResolve()
            healthStore.startWatchApp(with: configuration) { @Sendable _, error in
                Task {
                    guard await didResolve.resolve() else {
                        return
                    }
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if await didResolve.resolve() {
                    continuation.resume(throwing: CancellationError())
                }
            }
        }
    }
}
