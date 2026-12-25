//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

// swiftlint:disable file_types_order

import Foundation
import GroveFoundation
import GroveHealthKit
import GroveHealthKitUI
import GroveQuestionnaire
import GroveQuestionnaireFHIR
import GroveQuestionnaireUI
import GroveStudy
import GroveViews
import HealthKit
import MHCStudyDefinition
import MyHeartCountsShared
import SFSafeSymbols
import SwiftUI


struct HeartHealthDashboard: View {
    private struct MetricDescriptor: Identifiable {
        let keyPath: KeyPath<CVHScore, ScoreResult>
        var id: ObjectIdentifier { .init(keyPath) }
    }
    
    @Environment(StudyManager.self)
    private var studyManager
    
    @CVHScore private var cvhScore
    
    @State private var scoreResultToExplain: MetricDescriptor?
    @State private var isPresentingScoreSheet = false
    @State private var isPresentingPastTimedWalkTestResults = false
    
    var body: some View {
        Form {
            healthDashboard
        }
        // adaptive: deleting an entry (`DashboardEntriesSection`) presents a confirmation dialog, whose teardown re-hosts the sheet
        // on iOS 26.5 (see `OSQuirks.firstLevelSheetRehosting`)
        .adaptiveSheet(item: $scoreResultToExplain) { descriptor in
            NavigationStack {
                DetailedHealthStatsView(descriptor.keyPath)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            DismissButton()
                        }
                    }
            }
        }
        .adaptiveSheet(isPresented: $isPresentingScoreSheet) {
            NavigationStack {
                HeartHealthScoreSheet(
                    score: cvhScore,
                    components: $cvhScore.components
                )
            }
        }
        .adaptiveSheet(isPresented: $isPresentingPastTimedWalkTestResults) {
            NavigationStack {
                PastTimedWalkTestResults()
                    .taskPerformingAnchor()
            }
        }
    }
    
    @ViewBuilder private var healthDashboard: some View {
        Group {
            HealthDashboardSection {
                topSection
            }
            HealthDashboardGridSection(
                "Score Components",
                footer: "HHD_APPLE_WATCH_REQUIRED_FOOTER"
            ) {
                switch $cvhScore.preferredExerciseMetric {
                case .exerciseMinutes:
                    makeGridTile(for: \.physicalExerciseScore)
                case .stepCount:
                    makeGridTile(for: \.stepCountScore)
                }
                makeGridTile(for: \.sleepHealthScore)
                makeGridTile(for: \.dietScore)
                makeGridTile(for: \.mentalHealthScore)
                makeGridTile(for: \.bloodPressureScore)
                makeGridTile(for: \.bloodLipidsScore)
                makeGridTile(for: \.bloodGlucoseScore)
                makeGridTile(for: \.bodyMassIndexScore)
                makeGridTile(for: \.nicotineExposureScore)
            }
        }
        .makeBackgroundMatchFormBackground()
        learnMoreSection
        pastDataSection
    }
    
    
    @ViewBuilder private var topSection: some View {
        VStack {
            overallScoreButton
            HStack {
                Text("HEART_HEALTH_DASHBOARD_HEADER")
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.secondary)
                Spacer()
            }
                .padding(.horizontal)
        }
    }
    
    private var overallScoreButton: some View {
        Button {
            isPresentingScoreSheet = true
        } label: {
            VStack(spacing: 4) {
                OverallScoreGauge(score: cvhScore)
                if $cvhScore.hasLimitedData {
                    Text("HHD_LIMITED_DATA_DISCLAIMER")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: HealthDashboardConstants.gridComponentCornerRadius))
            .overlay(alignment: .topTrailing) {
                Image(systemSymbol: .infoCircle)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Heart Health Score")
        .accessibilityValue(overallScoreAccessibilityValue)
        .accessibilityHint("Shows how your score is calculated")
        .accessibilityIdentifier("MHC:OverallScore")
    }

    private var overallScoreAccessibilityValue: String {
        let scoreValue = OverallScoreGauge.accessibilityValue(for: cvhScore)
        guard $cvhScore.hasLimitedData else {
            return scoreValue
        }
        return "\(scoreValue), \(String(localized: "HHD_LIMITED_DATA_DISCLAIMER"))"
    }

    @ViewBuilder private var learnMoreSection: some View {
        if let learnMoreText = studyManager.localizedMarkdown(for: "LearnMore", in: .hhdExplainer) {
            Section("Understanding Your Heart Health Score") {
                MarkdownView(document: .init(metadata: [:], blocks: [.markdown(id: nil, rawContents: learnMoreText)]))
            }
        }
    }
    
    private var pastDataSection: some View {
        Section("Past Data") {
            Button {
                isPresentingPastTimedWalkTestResults = true
            } label: {
                HStack {
                    Text("PAST_TIMED_WALKING_RUNNING_TEST_RESULTS_BUTTON_TITLE")
                        .foregroundStyle(.textLabel)
                    Spacer()
                    DisclosureIndicator()
                }
            }
        }
    }
    
    private func makeGridTile(
        for scoreKeyPath: KeyPath<CVHScore, ScoreResult>
    ) -> some View {
        let score = $cvhScore[keyPath: scoreKeyPath]
        return HealthDashboardGridTile(
            title: score.sampleType.displayTitle,
            accessibilityIdentifier: score.sampleType.displayTitle(in: .enUS),
            accessibilityValue: Self.tileAccessibilityValue(for: score),
            headerInsets: .init(top: 0, leading: 8, bottom: 0, trailing: 0),
            onTap: {
                scoreResultToExplain = .init(keyPath: scoreKeyPath)
            }
        ) {
            VStack(spacing: 0) {
                ScoreResultGauge(scoreResult: score)
                    .frame(width: 80, height: 80)
                    .padding(.top, 4)
                    .padding(.bottom, -8)
                if let timeRange = score.timeRange, score.scoreAvailable {
                    // - For e.g. Sleep, we might prefer this saying "Today, 7:00" instead of just "7:00" which it would show currently
                    //   (if today's sleep session ended at 07AM), the reason being that the user might confuse the label with meaning that they slept for 7 hours.
                    // - For midnight, we might want to just have "Today" instead of "0:00"?
                    // - For the exersice tile, we might want to have "Last 7 days" instead of "0:00" (which is the end of the range)
                    Text(timeRange.upperBound.shortDescription())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Tap to learn more…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}


extension HeartHealthDashboard {
    /// The `KeyPaths` into the ``CVHScore`` where we allow manual in-app data entry.
    ///
    /// - Important: Must keep this list up to date with the dashboard config and app requirements!
    private static let cvhKeyPathsWithDataEntryEnabled: Set<KeyPath<CVHScore, ScoreResult>> = [
        \.dietScore,
        \.mentalHealthScore,
        \.bodyMassIndexScore,
        \.bloodLipidsScore,
        \.nicotineExposureScore,
        \.bloodGlucoseScore,
        \.bloodPressureScore
    ]
    
    static func canAddSample(for keyPath: KeyPath<CVHScore, ScoreResult>) -> Bool {
        cvhKeyPathsWithDataEntryEnabled.contains(keyPath)
    }

    /// The score of a dashboard tile, as VoiceOver reads it.
    fileprivate static func tileAccessibilityValue(for score: ScoreResult) -> String {
        if let value = score.score, !value.isNaN {
            String(localized: "Score Result: \(Int(value * 100)) percent")
        } else {
            String(localized: "No Data")
        }
    }
    
    
    /// Every tile's data entry is a questionnaire: the score questionnaires come from the study bundle, and the measurement
    /// questionnaires are generated (see ``DashboardEntryQuestionnaire``).
    ///
    /// A questionnaire brings its own navigation stack; nesting it in another one hides its primary action.
    @ViewBuilder
    static func addSampleSheet(for keyPath: KeyPath<CVHScore, ScoreResult>) -> some View {
        switch keyPath {
        case \.nicotineExposureScore:
            HealthDashboardQuestionnaireView(.studyBundle(questionnaireName: "NicotineExposure"))
        case \.dietScore:
            HealthDashboardQuestionnaireView(.studyBundle(questionnaireName: "Diet"))
        case \.mentalHealthScore:
            HealthDashboardQuestionnaireView(.studyBundle(questionnaireName: "WHO5"))
        case \.bodyMassIndexScore:
            HealthDashboardQuestionnaireView(.dataEntry(.bodyMassIndex))
        case \.bloodLipidsScore:
            HealthDashboardQuestionnaireView(.dataEntry(.bloodLipids))
        case \.bloodGlucoseScore:
            HealthDashboardQuestionnaireView(.dataEntry(.bloodGlucose))
        case \.bloodPressureScore:
            HealthDashboardQuestionnaireView(.dataEntry(.bloodPressure))
        default:
            EmptyView()
        }
    }
}


private struct HealthDashboardQuestionnaireView: View {
    enum Source {
        /// One of the study bundle's questionnaires, whose responses the server scores.
        case studyBundle(questionnaireName: String)
        /// A generated questionnaire, whose entered values the server extracts.
        case dataEntry(DashboardEntryQuestionnaire.Kind)
    }

    @Environment(MyHeartCountsStandard.self)
    private var standard

    @Environment(StudyManager.self)
    private var studyManager

    @Environment(HealthKit.self)
    private var healthKit

    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.locale)
    private var locale

    @Environment(\.calendar)
    private var calendar

    private let source: Source
    @State private var questionnaire: GroveQuestionnaire.Questionnaire?
    @State private var dataEntryQuestionnaire: DashboardEntryQuestionnaire?
    @State private var loadErrorDescription: String?

    var body: some View {
        Group {
            if let questionnaire {
                QuestionnaireSheet(questionnaire) { result in
                    switch result {
                    case .completed(let responses):
                        try await submit(responses)
                    case .cancelled:
                        break
                    }
                    dismiss()
                }
                // the date pickers must use the calendar the generated questionnaire's dates are in
                .environment(\.calendar, dataEntryQuestionnaire?.calendar ?? calendar)
            } else if let loadErrorDescription {
                ContentUnavailableView {
                    Label("Unable to Load Questionnaire", systemSymbol: .exclamationmarkTriangle)
                } description: {
                    Text(loadErrorDescription)
                }
            } else {
                ProgressView()
            }
        }
        .task {
            loadQuestionnaire()
        }
    }

    init(_ source: Source) {
        self.source = source
    }

    private func loadQuestionnaire() {
        switch source {
        case .studyBundle(let questionnaireName):
            do {
                guard let studyBundle = try studyManager.studyEnrollments.first?.studyBundle,
                      let fhirQuestionnaire = studyBundle.questionnaire(named: questionnaireName) else {
                    loadErrorDescription = "The study does not contain this questionnaire."
                    return
                }
                questionnaire = try GroveQuestionnaire.Questionnaire(fhirQuestionnaire, clock: .live(in: .current))
            } catch {
                loadErrorDescription = error.localizedDescription
            }
        case .dataEntry(let kind):
            let dataEntryQuestionnaire = DashboardEntryQuestionnaire(kind) { types in
                HealthWriteAccess(types.map { healthKit.healthStore.authorizationStatus(for: $0) })
            }
            self.dataEntryQuestionnaire = dataEntryQuestionnaire
            questionnaire = dataEntryQuestionnaire.questionnaire
        }
    }

    private func submit(_ responses: QuestionnaireResponses) async throws {
        guard let dataEntryQuestionnaire else {
            try await standard.add(responses, renderedIn: locale)
            return
        }
        // The response is what puts the entered values on the dashboard: the server extracts them.
        let responseID = try await standard.add(responses, renderedIn: locale, countsAsCompletedQuestionnaire: false)
        let samples = dataEntryQuestionnaire.healthKitSamples(from: responses, questionnaireResponseID: responseID)
        guard !samples.isEmpty else {
            return
        }
        // The response is already on its way to the server, so a failure here must not offer the participant to submit it again.
        do {
            try await HealthDataEntry.healthKit(samples).save(
                healthKitTypes: dataEntryQuestionnaire.kind.healthKitTypes.filter { type in
                    samples.contains { $0.memberSampleTypes.contains(type) }
                },
                savingToHealthApp: dataEntryQuestionnaire.savesToHealthApp(responses),
                healthKit: healthKit,
                standard: standard
            )
        } catch {
            logger.error("Unable to save the dashboard entry's HealthKit samples: \(error)")
        }
    }
}


extension HKSample {
    /// The sample types MHC needs write access to, to save this sample: a correlation's members' types, or the sample's own.
    fileprivate var memberSampleTypes: [HKSampleType] {
        if let correlation = self as? HKCorrelation {
            correlation.objects.map(\.sampleType)
        } else {
            [sampleType]
        }
    }
}
