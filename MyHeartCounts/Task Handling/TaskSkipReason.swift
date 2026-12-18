//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveScheduler


/// Why a task was completed without the participant doing it.
enum TaskSkipReason: String, Codable, Sendable {
    /// The participant has no Apple Watch paired, so they can't record an ECG.
    case noPairedAppleWatch
    /// The participant said they can't record an ECG, e.g. since their Apple Watch doesn't support it.
    case cannotRecordECGs
}


extension Outcome {
    /// Why the task was completed without the participant doing it. `nil` if they did it.
    ///
    /// Skipped tasks don't count as done, e.g. in the participation stats.
    @Property var skipReason: TaskSkipReason?
}
