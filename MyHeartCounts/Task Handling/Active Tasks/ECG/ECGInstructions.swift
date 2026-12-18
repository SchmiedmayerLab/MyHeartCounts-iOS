//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveViews
import MarkdownUI
import SFSafeSymbols
import SwiftUI


/// Explains how to record an ECG, and confirms once the participant recorded one.
///
/// The sheet doesn't complete any ECG task itself: ``ECGTaskCompletion`` does that, whether or not the sheet is open.
/// Saying "I Can't Record ECGs" skips the due ECG tasks.
struct ECGInstructionsSheet: View {
    @Environment(\.dismiss)
    private var dismiss
    @Environment(\.calendar)
    private var calendar
    @Environment(ECGTaskCompletion.self)
    private var ecgTaskCompletion
    
    @AccountFeatureFlagQuery(.isDebugModeEnabled)
    private var debugModeEnabled
    
    @State private var viewTimestamp = Date()
    @State private var didRecordECG = false
    /// Whether the result handler was called.
    @State private var didFinish = false
    
    private let resultHandler: @MainActor (_ success: Bool) -> Void
    
    var body: some View {
        content
            .navigationTitle("ECG")
            .interactiveDismissDisabled()
            .toolbar {
                if !didRecordECG {
                    ToolbarItem(placement: .cancellationAction) {
                        DismissButton()
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        menu
                    }
                }
            }
            .onChange(of: ecgTaskCompletion.latestECGDate) { _, date in
                if !didRecordECG, let date, calendar.compare(viewTimestamp, to: date, toGranularity: .minute) != .orderedDescending {
                    didRecordECG = true
                    finish(success: true)
                }
            }
            .onDisappear {
                finish(success: false)
            }
    }
    
    private var menu: some View {
        Menu {
            Button {
                // lets participants who can't record an ECG (e.g., without a suitable Apple Watch) move on from the task.
                // the due ECG tasks get skipped rather than completed, so the sheet's caller mustn't complete one.
                ecgTaskCompletion.skipDueTasks(because: .cannotRecordECGs)
                finish(success: false)
                dismiss()
            } label: {
                Label("I Can't Record ECGs", systemSymbol: .applewatchSlash)
            }
            if debugModeEnabled {
                // HealthKit doesn't let apps add ECGs, so this is the only way to test the success flow.
                Button {
                    didRecordECG = true
                    finish(success: true)
                } label: {
                    Label("Mark as Complete", systemSymbol: .checkmarkCircle)
                }
            }
        } label: {
            Image(systemSymbol: .ellipsisCircle)
                .accessibilityLabel("More")
        }
    }
    
    @ViewBuilder private var content: some View {
        if !didRecordECG {
            ScrollView {
                VStack(alignment: .leading) {
                    let text = String(localized: "ECG_INSTRUCTIONS_TEXT")
                    Markdown(text)
                        .padding(.horizontal)
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemSymbol: .checkmarkCircle)
                    .font(.system(size: 75))
                    .foregroundColor(.accentColor)
                    .accessibilityHidden(true)
                    .padding(.top, 30)
                Text("Success")
                    .font(.title)
                    .foregroundStyle(.primary)
                Text("Your ECG has successfully been recorded")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("OK")
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .bold()
                }
                .buttonStyleGlassProminent()
                .padding(.horizontal)
                .padding(.bottom, 60)
            }
        }
    }
    
    /// - parameter resultHandler: Called once: with `true` when the participant recorded an ECG, and with `false` when they said they can't
    ///     (which skips the due ECG tasks) or closed the sheet.
    init(resultHandler: @escaping @MainActor (Bool) -> Void) {
        self.resultHandler = resultHandler
    }
    
    private func finish(success: Bool) {
        guard !didFinish else {
            return
        }
        didFinish = true
        resultHandler(success)
    }
}
