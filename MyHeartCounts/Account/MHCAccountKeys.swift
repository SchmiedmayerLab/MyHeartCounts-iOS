//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

// swiftlint:disable discouraged_optional_boolean

@preconcurrency import FirebaseStorage
import Foundation
import GroveAccount
import GroveFoundation
import GroveLocalStorage
import MHCStudyDefinition
import SwiftUI


// MARK: Study & Enrollment

extension AccountDetails {
    /// The study variant selected during account onboarding, independent of the Firebase deployment.
    @AccountKey(
        id: "studyVariant",
        name: "Study Variant",
        options: .mutable,
        as: StudyVariant.self,
        initial: .empty(.stanford)
    )
    var studyVariant: StudyVariant?

    @AccountKey(
        id: "hasWithdrawnFromStudy",
        name: "Has withdrawn from Study",
        category: .other,
        options: .mutable,
        as: Bool.self
    )
    var hasWithdrawnFromStudy: Bool?
    
    /// The date the user first enrolled in the study.
    @AccountKey(
        id: "dateOfEnrollment",
        name: "Date of Enrollment",
        category: .other,
        options: .mutable,
        as: Date.self,
        initial: .empty(.distantPast)
    )
    var dateOfEnrollment: Date?
    
    /// The date the upload of the user's historical (i.e., pre-enrollment) HealthKit data concluded.
    ///
    /// Written once, after every batch of the historical export was processed without failures and every resulting file
    /// has reached the Firebase Storage. Does not cover `HKClinicalRecord`s, which take the live upload path.
    @AccountKey(
        id: "historicalHealthUploadCompletedDate",
        name: "Historical Health Upload Completed",
        category: .other,
        options: .mutable,
        as: Date.self,
        initial: .empty(.distantPast)
    )
    var historicalHealthUploadCompletedDate: Date?
    
    // NOTE: this is, for the time being, stored using GroveLocalStorage.
//    /// The date the current study actication, i.e. when the user logged in to the app and started/resumed their study participation.
//    @AccountKey(
//        id: "currentStudyActivationDate",
//        name: "Date of Enrollment",
//        category: .other,
//        options: .mutable,
//        as: Date.self,
//        initial: .empty(.distantPast)
//    )
//    var currentStudyActivationDate: Date?
    
    @AccountKey(
        id: "lastSignedConsentVersion",
        name: "Consent Version",
        as: String.self
    )
    var lastSignedConsentVersion: String?
    
    @AccountKey(
        id: "lastSignedConsentDate",
        name: "Consent Date",
        category: .other,
        options: .mutable,
        as: Date.self,
        initial: .empty(Date(timeIntervalSince1970: 0))
    )
    var lastSignedConsentDate: Date?
    
    @AccountKey(
        id: "didOptInToTrial",
        name: "Did Opt In to Trial",
        category: .other,
        options: .mutable,
        as: Bool.self
    )
    var didOptInToTrial: Bool?
    
    
    @AccountKey(
        id: "preferredWorkoutTypes",
        name: "Preferred Workout Types",
        category: .other,
        options: .mutable,
        as: WorkoutPreferenceSetting.WorkoutTypes.self,
        initial: .default(.init())
    )
    var preferredWorkoutTypes: WorkoutPreferenceSetting.WorkoutTypes?
    
    @AccountKey(
        id: "preferredNotificationTime",
        name: "Preferred Notification Time",
        category: .other,
        options: .mutable,
        as: WorkoutPreferenceSetting.NotificationTime.self,
        initial: .empty(.init(hour: 0))
    )
    var preferredNudgeNotificationTime: WorkoutPreferenceSetting.NotificationTime?
    
    @AccountKey(
        id: "lastActiveDate",
        name: "Last Active Date",
        category: .other,
        options: .mutable,
        as: Date.self,
        initial: .empty(.distantPast)
    )
    var lastActiveDate: Date?
}


// MARK: App-Specific Stuff

extension AccountDetails {
    @AccountKey(
        id: "fcmToken",
        name: "FCM Token",
        as: String.self
    )
    var fcmToken: String?
    
    @AccountKey(id: "enableAppDebugMode", name: "Enable App Debug Mode", as: Bool.self)
    var enableDebugMode: Bool?

    @AccountKey(id: "timeZone", name: "Time Zone", as: String.self)
    var timeZone: String?

    @AccountKey(id: "language", name: "Language", as: String.self)
    var language: String?
    
    @AccountKey(id: "preferredMeasurementSystem", name: "Preferred Measurement System", as: String.self)
    var preferredMeasurementSystem: String?
    
    @AccountKey(id: "extendedActivityNudgesOptIn", name: "Post-Trial Nudges Opt-In", as: Bool.self)
    var postTrialNudgesOptIn: Bool?
    
    /// Whether the participant's most recent Par-Q+ response clears them for physical activity.
    ///
    /// The backend computes this whenever a Par-Q+ response is uploaded; the app only ever reads it.
    /// `nil` if the participant hasn't answered the Par-Q+ yet.
    @AccountKey(id: "parQPlusCleared", name: "Par-Q+ Cleared", options: [], as: Bool.self)
    var parQPlusCleared: Bool?
    
    @AccountKey(
        id: "mostRecentOnboardingStep",
        name: "",
        category: .other,
        options: .mutable,
        as: OnboardingStep.self,
        initial: .default(.init(rawValue: ""))
    )
    var mostRecentOnboardingStep: OnboardingStep?
}


@KeyEntry(
    \.studyVariant, \.hasWithdrawnFromStudy,
    \.dateOfEnrollment, \.historicalHealthUploadCompletedDate, \.lastSignedConsentVersion, \.lastSignedConsentDate, \.didOptInToTrial,
    \.fcmToken, \.enableDebugMode, \.timeZone, \.language, \.preferredMeasurementSystem, \.lastActiveDate,
    \.mostRecentOnboardingStep, \.preferredWorkoutTypes, \.preferredNudgeNotificationTime, \.postTrialNudgesOptIn,
    \.parQPlusCleared
)
extension AccountKeys {}


// MARK: Other

extension LocalPreferenceKeys {
    static let studyActivationDate = LocalPreferenceKey<Date?>("studyActivationDate")
}
