//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveAccount
import GroveStudyDefinition
import GroveViews
import OSLog
import SwiftUI


private struct TaskContinuationAnchor: ViewModifier {
    @Environment(Account.self)
    private var account: Account?
    
    @Environment(TimedWalkingTest.self)
    private var timedWalkingTest
    
    @PerformTask private var performTask
    
    /// A currently active timed walk test session for which this view is responsible.
    ///
    /// Typically, timed walk test sessions are
    @State private var activeTimedWalkTestSession: TimedWalkingTest.ActiveSession?
    
    /// A timed walk test that ended while the app was closed, and that the participant has yet to confirm or discard.
    @State private var endedTimedWalkTest: TimedWalkingTestResult?
    @State private var viewState: ViewState = .idle
    
    private var isSignedIn: Bool {
        account?.signedIn == true
    }
    
    private var isAskingAboutEndedTimedWalkTest: Binding<Bool> {
        Binding {
            endedTimedWalkTest != nil
        } set: { isPresented in
            if !isPresented {
                endedTimedWalkTest = nil
            }
        }
    }
    
    func body(content: Content) -> some View {
        content
            .sheet(item: $activeTimedWalkTestSession) { session in
                // the result is handled in `completeTimedWalkTest(_:)`: the sheet only passes on the results of tests started from within it.
                TimedWalkingTestSheet(session.inProgressResult.test)
            }
            .onChange(of: timedWalkingTest.state, initial: true) { _, newState in
                switch newState {
                case .testActive(let session):
                    if session.isRecoveredTest {
                        activeTimedWalkTestSession = session
                    } else {
                        activeTimedWalkTestSession = nil
                    }
                case .idle:
                    activeTimedWalkTestSession = nil
                }
            }
            .task(id: isSignedIn) {
                // the result can only be uploaded once the participant is signed in.
                if isSignedIn {
                    await continueInterruptedTimedWalkTest()
                }
            }
            .alert(
                "Did you finish your test?",
                isPresented: isAskingAboutEndedTimedWalkTest,
                presenting: endedTimedWalkTest
            ) { test in
                Button("Yes, Save the Result") {
                    Task {
                        await completeTimedWalkTest {
                            try await timedWalkingTest.completeInterruptedTest(test)
                        }
                    }
                }
                // not `.destructive`, since SwiftUI would then add a "Cancel" button.
                Button("No, Discard It") {
                    timedWalkingTest.discardInterruptedTest()
                }
            } message: { test in
                let testName = String(localized: test.test.displayTitle)
                let startDate = test.startDate.formatted(date: .abbreviated, time: .shortened)
                Text("My Heart Counts was closed during your \(testName) on \(startDate). Please only save the result if you did the whole test.")
            }
            .viewStateAlert(state: $viewState)
    }
    
    private func continueInterruptedTimedWalkTest() async {
        switch timedWalkingTest.interruptedTest() {
        case .ongoing(let test):
            await completeTimedWalkTest {
                try await timedWalkingTest.resume(test)
            }
        case .ended(let test):
            endedTimedWalkTest = test
        case nil:
            break
        }
    }
    
    /// Marks the scheduled task as completed once `complete` returned the test's result.
    private func completeTimedWalkTest(_ complete: () async throws -> TimedWalkingTestResult?) async {
        let result: TimedWalkingTestResult?
        do {
            result = try await complete()
        } catch TimedWalkingTest.TestError.cancelled {
            // the participant cancelled the test.
            return
        } catch {
            viewState = .error(AnyLocalizedError(error: error))
            return
        }
        guard let result else {
            return
        }
        do {
            try performTask.reportCompletion(of: .timedWalkTest(result.test), startedAt: result.startDate)
        } catch {
            logger.error("Event completion failed: \(error)")
        }
    }
}


extension View {
    func taskContinuationAnchor() -> some View {
        self.modifier(TaskContinuationAnchor())
    }
}
