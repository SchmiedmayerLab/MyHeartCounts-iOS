//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Grove
import GroveConsent
import GroveFoundation
import GroveOnboarding
import GroveViews
import MHCStudyDefinition
import SFSafeSymbols
import SwiftUI


struct ConsentDisclaimers: View {
    struct DisclaimerConfig {
        let icon: SFSymbol
        let title: LocalizedStringResource
        let primaryText: LocalizedStringResource
        /// The step's "Learn More" text, or `nil` if the step has none.
        let learnMoreText: LocalizedStringResource?
        let stepId: OnboardingStep
    }
    
    @Environment(ManagedNavigationStack.Path.self)
    private var path
    @Environment(ConsentManager.self)
    private var consentManager
    
    let step: DisclaimerConfig
    let trailingSteps: [DisclaimerConfig]
    let studyVariant: StudyVariant
    let consentDoc: ConsentDocument
    /// Work that the consent step performs after storing the signed consent, before the flow continues.
    let onSigned: (@MainActor () async throws -> Void)?
    
    @State private var isShowingLearnMoreText = false
    
    var body: some View {
        OnboardingPage(symbol: step.icon, title: step.title, description: step.primaryText) {
            EmptyView()
        } footer: {
            actionButtons
        }
        .sheet(isPresented: $isShowingLearnMoreText) {
            if let learnMoreText = step.learnMoreText {
                OnboardingLearnMore(title: step.title, learnMoreText: learnMoreText)
            }
        }
        .onboardingStep(step.stepId)
        .injectingGrove()
    }
    
    @ViewBuilder private var actionButtons: some View {
        if step.learnMoreText != nil {
            PageActions(
                primaryTitle: "Continue",
                primaryAction: {
                    next()
                },
                secondaryTitle: "Learn More",
                secondaryAction: {
                    isShowingLearnMoreText = true
                }
            )
        } else {
            PageActions("Continue") {
                next()
            }
        }
    }
    
    init(
        step: DisclaimerConfig,
        trailing trailingSteps: some Collection<DisclaimerConfig>,
        studyVariant: StudyVariant,
        consentDoc: ConsentDocument,
        onSigned: (@MainActor () async throws -> Void)?
    ) {
        self.step = step
        self.trailingSteps = Array(trailingSteps)
        self.studyVariant = studyVariant
        self.consentDoc = consentDoc
        self.onSigned = onSigned
    }
    
    private func next() {
        if let next = trailingSteps.first {
            path.append {
                Self(step: next, trailing: trailingSteps.dropFirst(), studyVariant: studyVariant, consentDoc: consentDoc, onSigned: onSigned)
                    .injectingGrove()
            }
            return
        }
        // we've gone through all disclaimers; the participant reads the Participant Information Sheet (if the study has one),
        // then answers the Consent Comprehension questions about it, and then signs the consent.
        let showComprehension: @MainActor () -> Void = { [studyVariant, consentDoc, onSigned] in
            path.append {
                ComprehensionScreening(studyVariant: studyVariant, consentDoc: consentDoc, onSigned: onSigned)
                    .onboardingStep(.comprehension)
                    .injectingGrove()
            }
        }
        if let participantInformation = consentManager.loadParticipantInformation() {
            path.append {
                ParticipantInformationSheet(
                    document: participantInformation,
                    privacyNotice: consentManager.loadPrivacyNotice(),
                    continueAction: showComprehension
                )
                    .onboardingStep(.participantInformation)
                    .injectingGrove()
            }
        } else {
            showComprehension()
        }
    }
}


extension ConsentDisclaimers {
    init(studyVariant variant: StudyVariant, consentDoc: ConsentDocument, onSigned: (@MainActor () async throws -> Void)?) {
        let steps: [DisclaimerConfig] = [
            .studyOverview(variant),
            .trialComponent(variant),
            .dataCollection(variant),
            .risksAndBenefits(variant),
            .importantInformation(variant)
        ]
        self.init(step: steps[0], trailing: steps.dropFirst(), studyVariant: variant, consentDoc: consentDoc, onSigned: onSigned)
    }
}


extension ConsentDisclaimers.DisclaimerConfig {
    fileprivate static func studyOverview(_ variant: StudyVariant) -> Self {
        Self(
            icon: .textPageBadgeMagnifyingglass,
            title: "ONBOARDING_DISCLAIMER_1_TITLE",
            primaryText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_1_PRIMARY_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_1_PRIMARY_TEXT_IMPERIAL"
            ),
            learnMoreText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_1_LEARN_MORE_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_1_LEARN_MORE_TEXT_IMPERIAL"
            ),
            stepId: .disclaimer1
        )
    }
    
    fileprivate static func trialComponent(_ variant: StudyVariant) -> Self {
        Self(
            icon: .figureWalkMotion,
            title: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_2_TITLE",
                imperial: "ONBOARDING_DISCLAIMER_2_TITLE_IMPERIAL"
            ),
            primaryText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_2_PRIMARY_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_2_PRIMARY_TEXT_IMPERIAL"
            ),
            learnMoreText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_2_LEARN_MORE_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_2_LEARN_MORE_TEXT_IMPERIAL"
            ),
            stepId: .disclaimer2
        )
    }
    
    fileprivate static func dataCollection(_ variant: StudyVariant) -> Self {
        Self(
            icon: .lockSquareStack,
            title: "ONBOARDING_DISCLAIMER_3_TITLE",
            primaryText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_3_PRIMARY_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_3_PRIMARY_TEXT_IMPERIAL"
            ),
            learnMoreText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_3_LEARN_MORE_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_3_LEARN_MORE_TEXT_IMPERIAL"
            ),
            stepId: .disclaimer3
        )
    }
    
    fileprivate static func risksAndBenefits(_ variant: StudyVariant) -> Self {
        Self(
            icon: .documentOnClipboard,
            title: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_4_TITLE",
                imperial: "ONBOARDING_DISCLAIMER_4_TITLE_IMPERIAL"
            ),
            primaryText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_4_PRIMARY_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_4_PRIMARY_TEXT_IMPERIAL"
            ),
            learnMoreText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_4_LEARN_MORE_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_4_LEARN_MORE_TEXT_IMPERIAL"
            ),
            stepId: .disclaimer4
        )
    }
    
    /// States that the app is no medical service, and where to get urgent medical help instead.
    fileprivate static func importantInformation(_ variant: StudyVariant) -> Self {
        Self(
            icon: .crossCase,
            title: "ONBOARDING_DISCLAIMER_5_TITLE",
            primaryText: variant.localized(
                stanford: "ONBOARDING_DISCLAIMER_5_PRIMARY_TEXT",
                imperial: "ONBOARDING_DISCLAIMER_5_PRIMARY_TEXT_IMPERIAL"
            ),
            learnMoreText: nil,
            stepId: .disclaimer5
        )
    }
}


#if DEBUG
extension ConsentDocument {
    // periphery:ignore - dev
    /// Intended for use in SwiftUI `#Preview`s within MHC
    static let previewDoc = try! ConsentDocument(markdown: "Consent Text") // swiftlint:disable:this force_try
}
#endif
