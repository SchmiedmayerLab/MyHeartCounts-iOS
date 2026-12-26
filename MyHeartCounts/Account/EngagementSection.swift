//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

// swiftlint:disable file_types_order

import Foundation
import GroveHealthKit
import GroveScheduler
import GroveStudy
import SFSafeSymbols
import SwiftUI


/// Shows how often the participant did each kind of study activity.
///
/// Every tile is a button that leads to its activity. A tile whose activity the participant hasn't done yet prompts them to do it.
/// The only exception is the ECG tile of a participant who has ECGs, but no Apple Watch anymore: it only shows their number.
struct EngagementSection: View {
    /// What tapping a tile opens in a sheet.
    enum Destination: Identifiable {
        case tasks
        case surveys
        case articles
        case timedWalkTests
        
        var id: Self { self }
    }
    
    @Environment(AchievementsManager.self)
    private var achievementsManager
    @Environment(ECGTaskCompletion.self)
    private var ecgTaskCompletion
    
    @CompletedEventsQuery private var completedEvents: [Event]
    @MHCFirestoreQuery(fetching: TimedWalkingTestResult.self, timeRange: .ever)
    private var timedWalkTests
    @PerformTask private var performTask
    
    private let stats: ParticipationStatsProvider.Stats?
    @Binding private var destination: Destination?
    
    var body: some View {
        // `completedEvents` filters and sorts the queried events on every access, so read it only once.
        let completedEvents = self.completedEvents
        Section("Engagement") {
            VStack(spacing: 12) {
                tasksTile(completedEvents)
                tileRow {
                    surveysTile(completedEvents)
                    articlesTile(completedEvents)
                }
                tileRow {
                    if showsECGTile {
                        ecgTile
                    }
                    timedWalkTestsTile
                }
                streakTiles
            }
            .listRowInsets(.zero)
            .listRowBackground(Color.clear)
        }
    }
    
    /// Without an Apple Watch, the tile would only prompt the participant to do something they can't. ECGs they already have still count.
    private var showsECGTile: Bool {
        !ecgTaskCompletion.hidesECGTasks || stats?.recordedECGs?.isEmpty == false
    }
    
    private var ecgTile: some View {
        let takeECG: @MainActor () -> Void = { performTask(.ecg) }
        return EngagementTile(
            title: "ECGs Recorded",
            symbol: .waveformPathEcgRectangle,
            accentColor: .red,
            count: stats?.recordedECGs?.count,
            latest: stats?.recordedECGs?.map(\.date).max(),
            prompt: "Take ECG",
            action: ecgTaskCompletion.hidesECGTasks ? nil : takeECG
        )
        .accessibilityIdentifier("MHC:EngagementTile:ECGs")
    }
    
    private var timedWalkTestsTile: some View {
        EngagementTile(
            title: "Walk / Run Tests",
            symbol: .figureWalk,
            accentColor: .blue,
            count: $timedWalkTests.snapshot?.elements.count,
            latest: timedWalkTests.map(\.startDate).max(),
            prompt: "Take Test"
        ) {
            destination = .timedWalkTests
        }
        .accessibilityIdentifier("MHC:EngagementTile:TimedWalkTests")
    }
    
    @ViewBuilder private var streakTiles: some View {
        if let appEngagement = stats?.appEngagement {
            tileRow {
                StatCard(
                    title: "Current Streak",
                    value: appEngagement.currentLaunchAppStreak,
                    format: .weekCount,
                    symbol: .flameFill,
                    accentColor: .orange
                )
                if appEngagement.longestLaunchAppStreak >= 2 {
                    StatCard(
                        title: "Longest Streak",
                        value: appEngagement.longestLaunchAppStreak,
                        format: .weekCount,
                        symbol: .trophyFill,
                        accentColor: .yellow
                    )
                }
            }
        }
    }
    
    init(enrollment: StudyEnrollment, stats: ParticipationStatsProvider.Stats?, destination: Binding<Destination?>) {
        _completedEvents = .init(enrollment: enrollment)
        self.stats = stats
        _destination = destination
    }
    
    private func tasksTile(_ completedEvents: [Event]) -> some View {
        tile(
            "Tasks Done",
            symbol: .checkmarkCircleFill,
            color: .accentColor,
            prompt: "Start",
            id: "Tasks",
            trigger: .completeTask,
            events: completedEvents
        ) {
            destination = .tasks
        }
    }
    
    private func surveysTile(_ completedEvents: [Event]) -> some View {
        tile(
            "Surveys Answered",
            symbol: .listClipboardFill,
            color: .purple,
            prompt: "Answer Survey",
            id: "Surveys",
            trigger: .completeQuestionnaire,
            events: completedEvents.filter { $0.task.category == .questionnaire }
        ) {
            destination = .surveys
        }
    }
    
    private func articlesTile(_ completedEvents: [Event]) -> some View {
        tile(
            "Articles Read",
            symbol: .bookFill,
            color: .brown,
            prompt: "Read Article",
            id: "Articles",
            trigger: .readArticle,
            events: completedEvents.filter { $0.task.category == .informational }
        ) {
            destination = .articles
        }
    }
    
    /// - parameter trigger: The trigger that records the activity the tile stands for. Its events are synced to Firestore.
    /// - parameter events: The completed events on this device for the same activity.
    private func tile( // swiftlint:disable:this function_parameter_count
        _ title: LocalizedStringResource,
        symbol: SFSymbol,
        color: Color,
        prompt: LocalizedStringResource,
        id: String,
        trigger: Achievement.Trigger,
        events: [Event],
        action: @escaping @MainActor () -> Void
    ) -> some View {
        // neither source is always complete: events are missing after a reinstall, and the surveys that were answered
        // before the app had achievements were never recorded.
        let recorded = achievementsManager.timestamps(of: trigger)
        let completed = events.compactMap { $0.outcome?.completionDate }
        return EngagementTile(
            title: title,
            symbol: symbol,
            accentColor: color,
            count: max(recorded.count, completed.count),
            latest: (recorded + completed).max(),
            prompt: prompt,
            action: action
        )
        .accessibilityIdentifier("MHC:EngagementTile:\(id)")
    }
    
    /// Places tiles side by side, all as high as the highest one.
    private func tileRow(@ViewBuilder _ tiles: () -> some View) -> some View {
        HStack(spacing: 12) {
            tiles()
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}


private struct EngagementTile: View {
    let title: LocalizedStringResource
    let symbol: SFSymbol
    let accentColor: Color
    /// How often the participant did the activity. `nil` if this isn't known (yet).
    let count: Int?
    /// When the participant last did the activity.
    let latest: Date?
    /// The prompt shown instead of the count, if the participant hasn't done the activity yet.
    let prompt: LocalizedStringResource
    /// What tapping the tile does. `nil` if the participant can't do the activity at the moment.
    let action: (@MainActor () -> Void)?
    
    var body: some View {
        if let action {
            Button(action: action) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }
    
    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if count == 0 { // swiftlint:disable:this empty_count
                promptContent
            } else {
                countContent
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardTileBackground(cornerRadius: 14)
        .contentShape(Rectangle())
    }
    
    private var header: some View {
        HStack {
            Image(systemSymbol: symbol)
                .font(.callout)
                .foregroundStyle(accentColor)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            if action != nil {
                Image(systemSymbol: .chevronRight)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
    
    private var promptContent: some View {
        Text(prompt)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    
    @ViewBuilder private var countContent: some View {
        Group {
            if let count {
                Text(count, format: .number)
            } else {
                Text("—")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 22, weight: .bold, design: .rounded))
        .monospacedDigit()
        .contentTransition(.numericText(value: Double(count ?? 0)))
        if let latest {
            Text("Latest: \(latest, format: .dateTime.year().month(.abbreviated).day())")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
