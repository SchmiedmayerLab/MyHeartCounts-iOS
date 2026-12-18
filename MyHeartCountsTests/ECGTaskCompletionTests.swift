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


@Suite
struct ECGTaskCompletionTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
    
    @Test
    func anECGCompletesTasksDueOnTheSameDayOrEarlier() {
        let dueAtNoon = date(hour: 12)
        #expect(ECGTaskCompletion.ecg(recordedAt: date(hour: 9), completesTaskDueAt: dueAtNoon, calendar: calendar))
        #expect(ECGTaskCompletion.ecg(recordedAt: date(hour: 12), completesTaskDueAt: dueAtNoon, calendar: calendar))
        #expect(ECGTaskCompletion.ecg(recordedAt: date(hour: 24 * 3), completesTaskDueAt: dueAtNoon, calendar: calendar))
        #expect(!ECGTaskCompletion.ecg(recordedAt: date(hour: -1), completesTaskDueAt: dueAtNoon, calendar: calendar))
    }
    
    private func date(hour: Double) -> Date {
        Date(timeIntervalSince1970: 86_400 * 100 + hour * 3_600)
    }
}
