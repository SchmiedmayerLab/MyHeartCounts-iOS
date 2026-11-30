//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveAccount
import GroveConsent
import GroveFoundation
import GroveHealthKitBulkExport
import GroveNotifications
import GroveOnboarding
import GroveStudy
import GroveViews
import MHCStudyDefinition
import SFSafeSymbols
import SwiftUI


struct FinalEnrollmentStep: View {
    // swiftlint:disable attributes
    @Environment(ManagedNavigationStack.Path.self) private var path
    @Environment(MyHeartCountsStandard.self) private var standard
    @Environment(OnboardingDataCollection.self) private var onboardingData
    @Environment(StudyBundleLoader.self) private var studyLoader
    // swiftlint:enable attributes
    
    @State private var viewState: ViewState = .idle
    
    
    private var showTrialSection: Bool {
        onboardingData.trialOptInState == .optedIn
    }
    
    private var studyVariant: StudyVariant {
        DeferredConfigLoading.currentStudyVariant.effective(fallback: .stanford)
    }
    
    private var activitiesText: LocalizedStringResource {
        studyVariant.localized(
            stanford: "FINAL_ENROLLMENT_STEP_MESSAGE_SEVEN_DAYS",
            imperial: "FINAL_ENROLLMENT_STEP_MESSAGE_SEVEN_DAYS_IMPERIAL"
        )
    }
    
    private var everyDayText: LocalizedStringResource {
        studyVariant.localized(
            stanford: "FINAL_ENROLLMENT_STEP_MESSAGE_EVERY_DAY",
            imperial: "FINAL_ENROLLMENT_STEP_MESSAGE_EVERY_DAY_IMPERIAL"
        )
    }
    
    private var dataCollectionText: LocalizedStringResource {
        studyVariant.localized(
            stanford: "FINAL_ENROLLMENT_STEP_MESSAGE_DATA_COLLECTION",
            imperial: "FINAL_ENROLLMENT_STEP_MESSAGE_DATA_COLLECTION_IMPERIAL"
        )
    }
    
    private var trialText: LocalizedStringResource {
        studyVariant.localized(
            stanford: "FINAL_ENROLLMENT_STEP_MESSAGE_BASELINE",
            imperial: "FINAL_ENROLLMENT_STEP_MESSAGE_BASELINE_IMPERIAL"
        )
    }
    
    var body: some View {
        OnboardingPage(title: "Welcome to My Heart Counts", description: "What happens next:") {
            content
        } footer: {
            PageActions("Start", viewState: $viewState) {
                try await completeStudyEnrollment()
            }
        }
        .navigationBarBackButtonHidden(viewState != .idle)
    }
    
    @ViewBuilder private var content: some View {
        Grid(horizontalSpacing: 16, verticalSpacing: 16) {
            // the Imperial text covers the whole participation rather than the first 7 days
            let calendarSymbol = if #available(iOS 26, *), studyVariant == .stanford {
                SFSymbol._7Calendar
            } else {
                SFSymbol.calendar
            }
            OnboardingIconGridRow(icon: calendarSymbol, text: activitiesText)
            OnboardingIconGridRow(icon: .deskclock, text: everyDayText)
            OnboardingIconGridRow(icon: .chartLineTextClipboard, text: dataCollectionText)
            if showTrialSection {
                OnboardingIconGridRow(icon: .calendarBadgeClock, text: trialText)
            }
            OnboardingIconGridRow(
                icon: .arrowUpHeart,
                text: "FINAL_ENROLLMENT_STEP_MESSAGE_FOOTER"
            )
        }
        .padding(.leading)
    }
    
    
    private func completeStudyEnrollment() async throws {
        guard let study = try? studyLoader.studyBundle?.get() else {
            // guaranteed to be non-nil if we end up in this view
            return
        }
        try await standard.enroll(in: study)
        path.nextStep()
    }
}


#Preview {
    ManagedNavigationStack {
        FinalEnrollmentStep()
    }
    .environment(OnboardingDataCollection())
    .environment(StudyBundleLoader.shared)
    .previewWith(standard: MyHeartCountsStandard()) {
        MyHeartCounts.previewModels
        HistoricalHealthSamplesExportManager()
        BulkHealthExporter()
    }
}
