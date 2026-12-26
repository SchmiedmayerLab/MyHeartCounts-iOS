//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2023 Stanford University
//
// SPDX-License-Identifier: MIT
//

// swiftlint:disable file_length

import FirebaseCore
import FirebaseFunctions
import GroveAccount
import GroveConsent
import GroveHealthKitBulkExport
import GroveLicense
import GroveSensorKit
import GroveStudy
import GroveViews
import MHCStudyDefinition
import MyHeartCountsShared
import SFSafeSymbols
import SwiftUI


struct AccountSheet: View {
    private let dismissAfterSignIn: Bool
    // swiftlint:disable attributes
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettingsApp) private var openSettingsApp
    @Environment(Account.self) private var account
    @Environment(ConsentManager.self) private var consentManager: ConsentManager?
    @Environment(HistoricalHealthSamplesExportManager.self) private var historicalDataExportMgr
    @Environment(ManagedFileUpload.self) private var managedFileUpload
    @Environment(MyHeartCountsStandard.self) private var standard
    @Environment(SensorKitDataFetcher.self) private var sensorKitDataFetcher
    @Environment(StudyManager.self) private var studyManager
    // swiftlint:enable attributes
    
    @State private var viewState: ViewState = .idle
    @State private var isInSetup = false
    @State private var isPresentingFeedbackSheet = false
    @State private var withdrawalSigning: WithdrawalSigningRequest?
    @State private var activeAccountAction: AccountAction?
    /// Whether the participant's most recent consent agreed to the trial (the UK study's eCoach), if known.
    @State private var trialConsent: Bool? // swiftlint:disable:this discouraged_optional_boolean
    
    @AccountFeatureFlagQuery(.isDebugModeEnabled)
    private var debugModeEnabled
    
    @SensorAccessPermissions private var sensorAccessPermissions
    @StudyManagerQuery private var enrollments: [StudyEnrollment]
    
    var body: some View {
        NavigationStack {
            ZStack {
                if account.signedIn && !isInSetup {
                    AccountOverview(
                        close: .showCloseButton,
                        logout: .disabled,
                        deletion: .disabled
                    ) {
                        accountSheetExtraContent
                    }
                } else {
                    AccountSetup { _ in
                        if dismissAfterSignIn {
                            dismiss() // we just signed in, dismiss the account setup sheet
                        }
                    } header: {
                        AccountSetupHeader()
                    }
                    .onAppear {
                        isInSetup = true
                    }
                }
            }
            .sheet(isPresented: $isPresentingFeedbackSheet) {
                NavigationStack {
                    FeedbackForm()
                }
            }
            .sheet(item: $withdrawalSigning) { request in
                WithdrawalForm(document: request.document) {
                    request.finish(didSign: true)
                }
                .onDisappear {
                    // dismissing the form without signing it cancels the withdrawal
                    request.finish(didSign: false)
                }
            }
        }
        .accessibilityIdentifier("MHC:AccountSheet")
        .task(id: account.details?.didOptInToTrial) {
            await updateTrialConsent()
        }
        .viewStateAlert(state: $viewState)
        .accountActionAlert(currentAction: $activeAccountAction, perform: performAccountAction)
    }
    
    @ViewBuilder private var accountSheetExtraContent: some View {
        if let enrollment = enrollments.first {
            PromptedActionsDigest(context: .viewAll)
            Section("Study Participation") {
                studyParticipationSection(enrollment)
            }
            Section {
                dataProcessingRow
            }
        }
        Section {
            Button {
                openSettingsApp()
            } label: {
                Label("Change Language", systemSymbol: .globe)
            }
            Button {
                isPresentingFeedbackSheet = true
            } label: {
                Label("Send Feedback", systemSymbol: .textBubble)
            }
        }
        Section {
            AboutRow()
            PrivacyPolicyLink {
                Label("Privacy Policy", systemSymbol: .lockShield)
                    .foregroundStyle(.textLabel)
            }
            NavigationLink {
                ContributionsList(
                    projectLicense: .mit,
                    projectUrl: "https://github.com/SchmiedmayerLab/MyHeartCounts-iOS/"
                )
            } label: {
                Label("License Information", systemSymbol: .buildingColumns)
                    .foregroundStyle(.textLabel)
            }
            if debugModeEnabled || FeatureFlags.isTakingDemoScreenshots {
                NavigationLink {
                    DebugForm()
                } label: {
                    Label("Debug", systemSymbol: .wrenchAdjustable)
                        .foregroundStyle(.textLabel)
                }
            }
        }
        AccountMgmtSection(currentAction: $activeAccountAction)
            .disabled(viewState == .processing)
    }
    
    private var isProcessingHealthData: Bool {
        let uploadCategories = [ManagedFileUpload.Category.liveHealthUpload, .historicalHealthUpload]
        return historicalDataExportMgr.session?.state == .running
            || uploadCategories.contains(where: { managedFileUpload.isActive($0) })
    }
    
    private var isProcessingSensorKitData: Bool {
        managedFileUpload.progressByCategory.keys.contains { $0.id.contains("SensorKit") }
            || !sensorKitDataFetcher.activeActivities.isEmpty
    }
    
    @ViewBuilder private var dataProcessingRow: some View {
        if let text = { () -> LocalizedStringResource? in
            switch (isProcessingHealthData, isProcessingSensorKitData) {
            case (true, true):
                "Processing Health and SensorKit Data…"
            case (true, false):
                "Processing Health Data…"
            case (false, true):
                "Processing SensorKit Data…"
            case (false, false):
                nil
            }
        }() {
            let label = HStack {
                Text(text)
                Spacer()
                ProgressView()
            }
            if debugModeEnabled {
                NavigationLink {
                    DataProcessingDebugView()
                } label: {
                    label
                }
            } else {
                label
            }
        }
    }
    
    init(dismissAfterSignIn: Bool = true) {
        self.dismissAfterSignIn = dismissAfterSignIn
    }
    
    
    @ViewBuilder
    private func studyParticipationSection(_ enrollment: StudyEnrollment) -> some View {
        Link2(MyHeartCounts.website()) {
            HStack {
                makeEnrolledStudyRow(for: enrollment)
                Spacer()
                DisclosureIndicator()
            }
            .contentShape(Rectangle())
            .foregroundStyle(.textLabel)
        }
        NavigationLink("View Participation Stats") {
            ParticipationStatsView(enrollment: enrollment)
                .navigationTitle("Stats and Achievements")
                .navigationBarTitleDisplayMode(.inline)
                .taskPerformingAnchor()
        }
        trialToggles
        UpdateComorbiditiesButton()
        NavigationLink("Review Consent Forms") {
            SignedConsentForms()
        }
        if SensorKit.isAvailable && !sensorAccessPermissions.isFullyUndetermined {
            // if the SensorKit auth is fully undetermined (i.e., the user hasn't authorized any sensors),
            // we skip this button, since in that case the prompted action above will kick in.
            SensorKitButton()
        }
    }
    
    @ViewBuilder
    private func makeEnrolledStudyRow(for enrollment: StudyEnrollment) -> some View {
        if let studyInfo = enrollment.studyBundle?.studyDefinition.metadata {
            let locale = LocalizationKey(locale: studyManager.preferredLocale) ?? .enUS
            VStack(alignment: .leading) {
                if let title = studyInfo.title[locale] {
                    Text(title)
                        .font(.headline)
                }
                if let explainer = studyInfo.shortExplanationText[locale] {
                    Text(explainer)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text("Enrolled since: \(enrollment.enrollmentDate, format: .dateTime)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Study not available")
                .foregroundStyle(.secondary)
        }
    }
    
    private func withdrawFromStudy() async throws {
        if let withdrawalForm = consentManager?.loadWithdrawalForm() {
            // the study requires a signed record of the withdrawal, which is kept with the participant's consent forms.
            let didSign = await withCheckedContinuation { continuation in
                withdrawalSigning = WithdrawalSigningRequest(document: withdrawalForm, continuation: continuation)
            }
            guard didSign else {
                throw CancellationError()
            }
        }
        _ = try await Functions.functions()
            .httpsCallable("markAccountForStudyWithdrawal")
            .call([:])
        try await account.accountService.logout()
    }
    
    /// Runs in its own `Task`, because the action needs to outlive the alert that triggered it:
    /// the alert dismisses itself as soon as its button is tapped.
    private func performAccountAction(_ action: AccountAction) {
        viewState = .processing
        Task {
            do {
                switch action {
                case .logOut:
                    try await account.accountService.logout()
                case .withdraw:
                    try await withdrawFromStudy()
                }
                viewState = .idle
                dismiss()
            } catch is CancellationError {
                viewState = .idle
            } catch {
                viewState = .error(AnyLocalizedError(error: error, defaultErrorDescription: action.defaultErrorDescription))
            }
        }
    }
}


extension AccountSheet {
    /// A pending request for the participant to sign the study's withdrawal form, which the withdrawal waits for.
    @MainActor
    private final class WithdrawalSigningRequest: Identifiable {
        let document: ConsentDocument
        private var continuation: CheckedContinuation<Bool, Never>?
        
        init(document: ConsentDocument, continuation: CheckedContinuation<Bool, Never>) {
            self.document = document
            self.continuation = continuation
        }
        
        /// Resumes the waiting withdrawal; calls after the first one have no effect.
        func finish(didSign: Bool) {
            continuation?.resume(returning: didSign)
            continuation = nil
        }
    }
}


extension AccountSheet {
    /// The toggles for the trial's coaching messages.
    ///
    /// Participants who agreed to the trial (the UK study's eCoach) in their consent can leave it, and rejoin it later, without leaving the study;
    /// the post-trial nudges toggle shows while they take part.
    @ViewBuilder private var trialToggles: some View {
        let isTakingPart = account.details?.didOptInToTrial == true
        if isTakingPart || trialConsent == true {
            let studyVariant = DeferredConfigLoading.currentStudyVariant.effective(fallback: .stanford)
            AccountDetailToggle(
                \.didOptInToTrial,
                title: studyVariant.localized(stanford: "TRIAL_TOGGLE_TITLE", imperial: "ECOACH_TOGGLE_TITLE"),
                subtitle: studyVariant.localized(stanford: "TRIAL_TOGGLE_SUBTITLE", imperial: "ECOACH_TOGGLE_SUBTITLE")
            )
        }
        if isTakingPart {
            AccountDetailToggle(
                \.postTrialNudgesOptIn,
                title: "POST_TRIAL_ACTIVITY_NUDGES_TOGGLE_TITLE",
                subtitle: "POST_TRIAL_ACTIVITY_NUDGES_TOGGLE_SUBTITLE"
            )
        }
    }
    
    private func updateTrialConsent() async {
        guard trialConsent == nil else {
            return
        }
        if account.details?.didOptInToTrial == true {
            // only participants whose consent agreed to the trial take part in it;
            // remembering this keeps the toggle visible after they switch it off.
            trialConsent = true
        } else {
            trialConsent = await standard.latestConsentAgreesToTrial()
        }
    }
}


extension AccountSheet {
    /// A toggle that edits one of the participant's boolean account details.
    private struct AccountDetailToggle: View {
        @Environment(Account.self)
        private var account
        
        private let keyPath: any WritableKeyPath<AccountDetails, Bool?> & Sendable // swiftlint:disable:this discouraged_optional_boolean
        private let title: LocalizedStringResource
        private let subtitle: LocalizedStringResource
        
        @State private var value = false
        @State private var updateTask: Task<Void, Never>?
        @State private var shouldHandleUpdates = true
        
        var body: some View {
            Toggle(isOn: $value) {
                VStack(alignment: .leading) {
                    Text(title)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: account.details?[keyPath: keyPath] ?? false, initial: true) { _, newValue in
                shouldHandleUpdates = false
                value = newValue
                shouldHandleUpdates = true
            }
            .onChange(of: value) { _, newValue in
                updateTask?.cancel()
                guard shouldHandleUpdates else {
                    return
                }
                updateTask = Task {
                    do {
                        try await Task.sleep(for: .seconds(0.25))
                        var details = AccountDetails()
                        details[keyPath: keyPath] = newValue
                        try await account.accountService.updateAccountDetails(AccountModifications(modifiedDetails: details))
                    } catch {
                        // we silently ignore the error here
                    }
                }
            }
        }
        
        init(
            _ keyPath: any WritableKeyPath<AccountDetails, Bool?> & Sendable, // swiftlint:disable:this discouraged_optional_boolean
            title: LocalizedStringResource,
            subtitle: LocalizedStringResource
        ) {
            self.keyPath = keyPath
            self.title = title
            self.subtitle = subtitle
        }
    }
}

extension AccountSheet {
    private struct AboutRow: View {
        // swiftlint:disable attributes
        @Environment(Account.self) private var account
        @Environment(StudyBundleLoader.self) private var studyBundleLoader
        // swiftlint:enable attributes
        @StudyManagerQuery private var enrollments: [StudyEnrollment]
        
        @State private var showExtendedInfo = false
        
        var body: some View {
            LabeledContent {
                let bundle = Bundle.main
                Text(bundle.appVersion)
            } label: {
                Label("My Heart Counts", systemSymbol: .infoCircle)
                    .foregroundStyle(.textLabel)
            }
            .onTapGesture(count: 5) {
                showExtendedInfo = true
            }
            .accessibilityElement()
            .accessibilityIdentifier("MHC:AboutRow")
            .sheet(isPresented: $showExtendedInfo) {
                NavigationStack {
                    extendedInfoForm
                        .navigationTitle("Extended Info" as String)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                DismissButton()
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .accessibilityIdentifier("MHC:AboutRow:ExtendedInfoSheet")
            }
        }

        private var extendedInfoForm: some View {
            Form {
                Section {
                    let bundle = Bundle.main
                    LabeledContent("Version" as String, value: bundle.appVersion)
                    LabeledContent("Build" as String, value: bundle.appBuildNumber?.description ?? "n/a")
                }
                Section {
                    LabeledContent("Project ID" as String, value: FirebaseApp.app()?.options.projectID ?? "n/a")
                    LabeledContent("Account ID" as String, value: account.details?.accountId ?? "n/a")
                    LabeledContent(
                        "Study Variant" as String,
                        value: DeferredConfigLoading.currentStudyVariant.effective()?.rawValue ?? "n/a"
                    )
                    LabeledContent("Study Backend" as String, value: DeferredConfigLoading.activeFirebaseConfig?.description ?? "n/a")
                    LabeledContent("Storage Bucket" as String, value: FirebaseApp.app()?.options.storageBucket ?? "n/a")
                    LabeledContent(
                        "Data Collection Bucket" as String,
                        value: DeferredConfigLoading.activeDataCollectionBucket ?? "n/a (uses Storage Bucket)"
                    )
                }
                Section {
                    LabeledContent("Study Revision (enrolled)" as String, value: enrollments.first?.studyRevision.description ?? "n/a")
                    LabeledContent(
                        "Study Revision (fetched)" as String,
                        value: (try? studyBundleLoader.studyBundle?.get())?.studyDefinition.studyRevision.description ?? "n/a"
                    )
                    LabeledContent(
                        "lastSignedConsentVersion" as String,
                        value: account.details?.lastSignedConsentVersion?.description ?? "n/a"
                    )
                }
            }
        }
    }
}


extension AccountSheet {
    private struct AccountMgmtSection: View {
        typealias ViewAction = AccountAction
        @Environment(\.editMode)
        private var editMode
        
        @Binding var currentAction: ViewAction?
        
        private var enabledActions: Set<ViewAction> {
            // Imperial participants found "Withdraw from Study" hard to discover behind "Edit", so their account sheet always lists it.
            let alwaysOfferWithdrawal = DeferredConfigLoading.currentStudyVariant.effective() == .imperial
            if alwaysOfferWithdrawal {
                return [.logOut, .withdraw]
            } else {
                let isEditing = editMode?.wrappedValue == .active
                return isEditing ? [.withdraw] : [.logOut]
            }
        }
        
        var body: some View {
            let enabledActions = self.enabledActions
            Section {
                if enabledActions.contains(.logOut) {
                    makeButton(for: .logOut)
                }
                if enabledActions.contains(.withdraw) {
                    makeButton(for: .withdraw)
                }
            } footer: {
                Footer()
            }
        }
        
        @ViewBuilder
        private func makeButton(for action: ViewAction) -> some View {
            Button(action.title, role: .destructive) {
                currentAction = action
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .disabled(currentAction != nil)
        }
    }
}


extension AccountSheet {
    private struct Footer: View {
        @State private var kittenMode = KittenMode()

        var body: some View {
            Text(verbatim: "Made with ❤️ in Stanford🎸, Hamburg⚓️, and Munich🥨")
                .frame(maxWidth: .infinity, minHeight: 47, maxHeight: 47, alignment: .center)
                .onTapGesture {
                    releaseCritter()
                }
                .listRowInsets(.zero)
                .padding(.top)
        }

        private func releaseCritter() {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let scene = scenes.first(where: { $0.activationState == .foregroundActive }) {
                kittenMode.releaseCritter(in: scene)
            }
        }
    }
}


extension AccountSheet {
    fileprivate enum AccountAction {
        case logOut
        case withdraw
    }
    
    
    @Observable
    fileprivate final class AccountSheetModel {
        var activeAction: AccountAction?
    }
}


extension AccountSheet.AccountAction {
    var title: LocalizedStringResource {
        switch self {
        case .logOut:
            "Log Out"
        case .withdraw:
            "Withdraw from Study"
        }
    }
    
    var shortTitle: LocalizedStringResource {
        switch self {
        case .logOut:
            "Log Out"
        case .withdraw:
            "Withdraw"
        }
    }
    
    var confirmationTitle: LocalizedStringResource {
        switch self {
        case .logOut:
            "Log Out"
        case .withdraw:
            "Withdraw from Study"
        }
    }
    
    var confirmationMessage: LocalizedStringResource {
        switch self {
        case .logOut:
            "Are you sure you want to log out?"
        case .withdraw:
            "Are you sure you want to withdraw from the My Heart Counts study?\nYou can re-enroll later if you choose."
        }
    }
    
    var defaultErrorDescription: LocalizedStringResource {
        switch self {
        case .logOut:
            "Failed to log out"
        case .withdraw:
            "Failed to withdraw from study"
        }
    }
}


extension AccountOverviewOperationLabels {
    fileprivate static let withdrawFromStudy = Self(
        formButton: "Withdraw from Study",
        confirmationAlertTitle: "Withdraw from Study",
        confirmationAlertMessage: "Are you sure you want to withdraw from the My Heart Counts study?\nYou can re-enroll later if you choose.",
        confirmationAlertSubmitButton: "Withdraw"
    )
}


extension View {
    fileprivate func accountActionAlert(
        currentAction: Binding<AccountSheet.AccountAction?>,
        perform: @MainActor @escaping (_ action: AccountSheet.AccountAction) -> Void
    ) -> some View {
        self.alert(currentAction.wrappedValue?.title ?? "", item: currentAction) { action in
            Button(role: .destructive) {
                perform(action)
            } label: {
                Text(action.shortTitle)
            }
            Button(role: .cancel, action: {}) {
                Text("Cancel")
            }
        } message: { action in
            Text(action.confirmationMessage)
        }
    }
}
