//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveHealthKit
import SFSafeSymbols
import SwiftUI


/// All values the participant entered on a dashboard tile, most recent first.
private struct AllDashboardEntriesList: View {
    @MHCFirestoreQuery<DashboardEntry> private var entries: [DashboardEntry]

    var body: some View {
        Form {
            Section {
                ForEach(entries) { entry in
                    DashboardEntryRow(entry: entry)
                }
            } footer: {
                DashboardEntriesFooter()
            }
        }
        .navigationTitle("Your Entries")
    }

    init(kind: DashboardEntryQuestionnaire.Kind) {
        _entries = .init(kind: kind)
    }
}


private struct DashboardEntriesFooter: View {
    var body: some View {
        Text("Values you entered with an earlier version of My Heart Counts aren't listed here. If they're in the Health app, you can delete them there.") // swiftlint:disable:this line_length
    }
}


/// An entry, which the participant can delete by swiping.
private struct DashboardEntryRow: View {
    @Environment(HealthKit.self)
    private var healthKit

    let entry: DashboardEntry
    @State private var isConfirmingDeletion = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.measurement.valueDescription)
                    .monospacedDigit()
                if let detail = entry.measurement.detail {
                    Text(detail)
                        .foregroundStyle(.secondary)
                }
            }
            Text(entry.date, format: .dateTime.year().month().day().hour().minute())
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("MHC:DashboardEntry")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // not `.destructive`: the entry disappears only once the participant confirms
            Button("Delete", systemSymbol: .trash) {
                isConfirmingDeletion = true
            }
            .tint(.red)
        }
        .confirmationDialog("Delete This Entry?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("Delete Entry", role: .destructive) {
                let healthStore = healthKit.healthStore
                Task {
                    await entry.delete(from: healthStore)
                }
            }
        } message: {
            if entry.kind.healthKitTypes.isEmpty {
                Text("The value will be removed from your dashboard. The data you share with the study keeps a record of it, marked as deleted.") // swiftlint:disable:this line_length
            } else {
                Text("The value will be removed from your dashboard and from the Health app. The data you share with the study keeps a record of it, marked as deleted.") // swiftlint:disable:this line_length
            }
        }
    }
}


/// The values the participant entered on a dashboard tile, most recent first, which they can delete; e.g., to correct a mistyped value.
struct DashboardEntriesSection: View {
    /// How many entries the section lists itself; the rest are behind "Show All Entries".
    private static let numListedEntries = 5

    private let kind: DashboardEntryQuestionnaire.Kind
    @MHCFirestoreQuery<DashboardEntry> private var entries: [DashboardEntry]

    var body: some View {
        Section {
            if entries.isEmpty {
                Text("No Entries")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries.prefix(Self.numListedEntries)) { entry in
                    DashboardEntryRow(entry: entry)
                }
                if entries.count > Self.numListedEntries {
                    NavigationLink("Show All Entries") {
                        AllDashboardEntriesList(kind: kind)
                    }
                }
            }
        } header: {
            Text("Your Entries")
        } footer: {
            DashboardEntriesFooter()
        }
    }

    init(_ kind: DashboardEntryQuestionnaire.Kind) {
        self.kind = kind
        _entries = .init(kind: kind)
    }
}


extension DashboardEntry.Measurement {
    /// The entered values, as the participant entered them.
    var valueDescription: String {
        switch self {
        case let .bloodPressure(systolic, diastolic):
            // e.g. "120/80 mmHg"
            Self.format(DashboardEntry.Value(value: systolic.value, unit: nil)) + "/" + Self.format(diastolic)
        case .bloodGlucose(let value, mealTime: _), .hbA1c(let value), .bodyMassIndex(let value), .ldlCholesterol(let value):
            Self.format(value)
        case let .weightAndHeight(weight, height):
            // e.g. "70 kg, 5 ft 9 in"
            [Self.format(weight), height.map(Self.format).joined(separator: " ")].formatted(.list(type: .and, width: .narrow))
        }
    }

    /// What the entered values are, where the tile's entries differ in it.
    var detail: String? {
        switch self {
        case .bloodPressure, .ldlCholesterol:
            nil
        case .bloodGlucose(_, let mealTime):
            mealTime?.title
        case .hbA1c:
            DashboardEntryQuestionnaire.GlucoseKind.hbA1c.title
        case .weightAndHeight:
            nil
        case .bodyMassIndex:
            DashboardEntryQuestionnaire.BMIInputMode.bodyMassIndex.title
        }
    }

    private static func format(_ value: DashboardEntry.Value) -> String {
        let number = value.value.formatted(.number.precision(.fractionLength(0...2)))
        return value.unit.map { "\(number) \($0)" } ?? number
    }
}


extension MHCFirestoreQuery where Element == DashboardEntry {
    /// The participant's entries of `kind`, most recent first.
    init(kind: DashboardEntryQuestionnaire.Kind) {
        self.init(
            collection: .user(path: "questionnaireResponses"),
            filter: .field("questionnaire", in: kind.canonicalRange),
            decoder: DashboardEntry.FirestoreDecoder(),
            sort: [KeyPathComparator(\DashboardEntry.date, order: .reverse)]
        )
    }
}


extension DashboardEntryQuestionnaire.Kind {
    /// The kind of the entries of a dashboard tile, if the participant enters its values through a dashboard entry questionnaire.
    init?(_ keyPath: KeyPath<CVHScore, ScoreResult>) {
        switch keyPath {
        case \.bloodPressureScore:
            self = .bloodPressure
        case \.bloodGlucoseScore:
            self = .bloodGlucose
        case \.bodyMassIndexScore:
            self = .bodyMassIndex
        case \.bloodLipidsScore:
            self = .bloodLipids
        default:
            return nil
        }
    }
}
