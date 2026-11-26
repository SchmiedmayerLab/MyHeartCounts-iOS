//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveScheduler
import GroveStudy
import GroveViews
import SFSafeSymbols
import SwiftUI


/// The View for the "Home" tab in the root tab view.
struct HomeTab: RootViewTab {
    static var tabTitle: LocalizedStringResource { "Home" }
    static var tabSymbol: SFSymbol { .heart }
    
    @Environment(StudyManager.self)
    private var studyManager
    
    @DailyNudge private var dailyNudge
    
    var body: some View {
        NavigationStack {
            Form {
                topActionsFormContent
                TasksList(
                    mode: .upcoming(includeIndefinitePastTasks: true, showFallbackTasks: false),
                    timeRange: .today,
                    headerConfig: .custom("Today's Tasks"),
                    eventGroupingConfig: .none,
                    noTasksMessageLabels: .init(title: "You're All Set")
                )
                missedEventsSection
                learnMoreSection
            }
            .navigationTitle("My Heart Counts")
            .toolbar {
                accountToolbarItem
                ToolbarItem {
                    ParticipationStatsButton()
                }
            }
        }
    }
    
    @ViewBuilder private var topActionsFormContent: some View {
        if let dailyNudge {
            Section {
                VStack(alignment: .leading) {
                    Text(dailyNudge.title)
                        .font(.headline)
                    Text(dailyNudge.message)
                        .font(.subheadline)
                }
            }
        }
        PromptedActionsDigest(context: .completePending)
    }
    
    @ViewBuilder private var missedEventsSection: some View {
        if let dateOfEnrollment = studyManager.studyEnrollments.first?.enrollmentDate {
            MissedEventsSection(dateOfEnrollment: dateOfEnrollment)
        }
    }
    
    private var learnMoreSection: some View {
        Section {
            Link2(MyHeartCounts.website()) {
                HStack {
                    Text("About the My Heart Counts Study")
                    Spacer()
                    Image(systemSymbol: .arrowUpRightSquare)
                }
            }
        }
    }
}


extension HomeTab {
    private struct MissedEventsSection: View {
        @MissedEventQuery private var missedEvents: [Event]
        
        var body: some View {
            // `missedEvents` filters the queried events on every access, so read it only once.
            let numMissedTasks = missedEvents.count
            if numMissedTasks > 0 {
                Section {
                    NavigationLink {
                        Form {
                            TasksList(
                                mode: .missed,
                                timeRange: .weeks(2),
                                headerConfig: .custom("Missed Tasks"),
                                eventGroupingConfig: .byDay,
                                noTasksMessageLabels: .init(title: "No Missed Tasks")
                            )
                        }
                        .navigationTitle("Missed Tasks")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label(symbol: .calendar) {
                            VStack(alignment: .leading) {
                                Text("Missed Tasks")
                                    .fontWeight(.medium)
                                Text("\(numMissedTasks) missed tasks")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        
        init(dateOfEnrollment: Date) {
            _missedEvents = .init(in: TasksList.effectiveTimeRange(for: .weeks(2), cal: .current), dateOfEnrollment: dateOfEnrollment)
        }
    }
}
