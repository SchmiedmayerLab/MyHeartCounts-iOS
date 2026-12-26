//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveFoundation
import GroveHealthKitFHIR
import GroveKeychainStorage
import GroveLocalStorage
import GroveStudy
import OSLog
import Synchronization


/// The app's one HealthKit exporter, kept from one batch to the next, as building it reads the keychain.
///
/// Every batch asks for it through ``current(forBatchOf:)``, which reads the signed-in participant, their study enrollment, and the
/// app and host facts at that moment, and builds a new exporter if the kept one states anything else. So a batch never converts
/// under an enrollment, or the lack of one, that no longer holds, and nothing has to refresh the exporter when one changes.
final class HealthKitExporterHolder: Module, DefaultInitializable, @unchecked Sendable {
    /// An exporter, the participant it converts for, whom staging stores with every row it inserts, and the facts it states.
    struct Current: Sendable {
        let exporter: HealthKitFHIRExporter
        let subject: FHIRExchangeSubject
        let facts: ConversionFacts

        /// This, if it states a study.
        ///
        /// - throws: ``FHIRExchangeStateError/missingStudyEnrollment`` otherwise.
        func requiringStudy() throws -> Self {
            guard facts.study != nil else {
                throw FHIRExchangeStateError.missingStudyEnrollment
            }
            return self
        }
    }

    /// Whom an exporter converts for, and where their study enrollment and the identity secret are read from.
    struct Participant: Sendable {
        var subject: FHIRExchangeSubject
        var studyManager: StudyManager?
        var stateStore: FHIRExchangeStateStore
    }

    // swiftlint:disable attributes
    @Dependency(FirebaseConfiguration.self) private var firebaseConfiguration
    @Dependency(LocalStorage.self) private var localStorage
    @Dependency(StudyManager.self) private var studyManager: StudyManager?
    // swiftlint:enable attributes

    private let kept = Mutex<Current?>(nil)

    #if DEBUG
    /// Stands in for the signed-in participant and the app's exchange state, which a test has no way to supply.
    var testing: Participant?
    #endif

    nonisolated init() {}

    func configure() {
        Task(priority: .utility) {
            Self.removeRetiredLedger()
        }
    }

    /// The exporter and subject of a batch captured under `accountDataGeneration`, for the enrollment as it stands right now.
    ///
    /// It states no study while the participant isn't enrolled. Only what they enter before that may be converted so; what
    /// HealthKit delivers again takes ``healthKitExporter(forBatchOf:)``.
    ///
    /// - throws: The account's error while none is signed in, and ``FHIRExchangeDestinationError/accountChanged`` for a batch of
    ///     another account generation, so a batch captured before a logout never exports under the next account.
    func current(forBatchOf accountDataGeneration: Int) async throws -> Current {
        let participant = try await participant(accountDataGeneration: accountDataGeneration)
        let facts = try await ConversionFacts.current(study: await participant.studyManager?.enrolledStudy)
        // After reading the account: a logout since the batch was captured must not have it converted for the next one.
        try FHIRExchangeDestination.validateWrites(for: accountDataGeneration)
        return try kept.withLock { kept in
            if let kept, kept.subject.isNamed(by: participant.subject.identity), kept.facts == facts {
                return kept
            }
            let current = Current(
                exporter: try participant.stateStore.healthKitExporter(subject: participant.subject, facts: facts),
                subject: participant.subject,
                facts: facts
            )
            kept = current
            return current
        }
    }

    /// The exporter of a batch HealthKit delivers again if it fails, captured under `accountDataGeneration`; it always states a
    /// study.
    ///
    /// - throws: ``FHIRExchangeStateError/missingStudyEnrollment`` when there is no enrollment to state, and as
    ///     ``current(forBatchOf:)`` does.
    func healthKitExporter(forBatchOf accountDataGeneration: Int) async throws -> HealthKitFHIRExporter {
        try await current(forBatchOf: accountDataGeneration).requiringStudy().exporter
    }

    private func participant(accountDataGeneration: Int) async throws -> Participant {
        #if DEBUG
        if let testing {
            return testing
        }
        #endif
        return Participant(
            subject: try await firebaseConfiguration.fhirExchangeSubject,
            studyManager: studyManager,
            stateStore: FHIRExchangeStateStore(localStorage: localStorage, accountDataGeneration: accountDataGeneration)
        )
    }
}


// MARK: Retired Ledger Cleanup

extension HealthKitExporterHolder {
    /// Removes what the exchange-event ledger of earlier builds left behind: its directory, the lock file beside it,
    /// and its keychain item.
    ///
    /// A failure is logged and retried on the next launch; the preference is set only once every step succeeded.
    private static func removeRetiredLedger() {
        let preferences = LocalPreferencesStore.standard
        guard !preferences[.didRemoveRetiredExchangeLedger] else {
            return
        }
        let support = URL.applicationSupportDirectory
        let leftovers = [
            support.appending(path: "FHIRExchangeLedger", directoryHint: .isDirectory),
            support.appending(path: "FHIRExchangeLedger.lock", directoryHint: .notDirectory)
        ]
        do {
            for url in leftovers where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: url)
            }
            try KeychainStorage().deleteCredentials(
                for: .genericPassword(
                    forService: "edu.stanford.MyHeartCounts.fhirExchangeLedger",
                    storage: .keychain(requireUserPresence: false, accessGroup: nil)
                )
            )
            preferences[.didRemoveRetiredExchangeLedger] = true
        } catch {
            logger.error("Unable to remove the retired FHIR exchange ledger: \(error)")
        }
    }
}


extension LocalPreferenceKeys {
    /// Whether the files and the keychain item of the retired exchange-event ledger are gone.
    fileprivate static let didRemoveRetiredExchangeLedger = LocalPreferenceKey<Bool>("didRemoveRetiredExchangeLedger", default: false)
}
