//
// This source file is part of the My Heart Counts iOS application based on the Stanford Spezi Template Application project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveStudy
import SFSafeSymbols
import SwiftUI


/// The tab showing the participation stats and achievements.
struct ParticipationStatsTab: RootViewTab {
    static var tabTitle: LocalizedStringResource {
        // intentionally shorter than the navigation title ("Stats and Achievements"), so that it fits in the tab bar item.
        "Stats"
    }
    static var tabSymbol: SFSymbol { .medalStar }
    
    // Important: we currently assume that there is only ever at most one enrollment, and that that enrollment will always be the MHC one.
    // this is correct currently, bc we don't have sub-studies yet, but might change at some point down the road.
    @StudyManagerQuery private var enrollments: [StudyEnrollment]
    
    var body: some View {
        NavigationStack {
            Group {
                if let enrollment = enrollments.first {
                    ParticipationStatsView(enrollment: enrollment, infoButtonPlacement: .topBarLeading)
                } else {
                    ContentUnavailableView("Study not available", systemSymbol: Self.tabSymbol)
                }
            }
            .toolbar {
                accountToolbarItem
            }
        }
    }
}
