//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveQuestionnaire


// The answer options of the dashboard entry questionnaires. Their codes are a contract with the server (see
// ``DashboardEntryQuestionnaire``); the meal times' codes are also those of the stats documents' `mealTime`.
extension DashboardEntryQuestionnaire {
    /// What the participant enters on the blood glucose tile.
    enum GlucoseKind: String, QuestionnaireOption {
        case reading
        case hbA1c = "hba1c"

        static var system: URL? {
            codeSystem("glucose-kind")
        }

        var title: String {
            switch self {
            case .reading: String(localized: "Blood Glucose Reading")
            case .hbA1c: String(localized: "HbA1c")
            }
        }
        
        var explanation: String {
            switch self {
            case .reading: String(localized: "A single measurement, for example from a finger-prick test or a lab test.")
            case .hbA1c: String(localized: "Your average blood glucose over the past 2–3 months, from a lab test.")
            }
        }
    }

    /// When a blood glucose reading was taken, relative to a meal. The codes are those of the stats documents' `mealTime`.
    enum MealTime: String, QuestionnaireOption {
        case beforeMeal
        case afterMeal

        static var system: URL? {
            codeSystem("meal-time")
        }

        var title: String {
            switch self {
            case .beforeMeal: String(localized: "Before Meal")
            case .afterMeal: String(localized: "After Meal")
            }
        }
    }

    /// How the participant enters their BMI.
    enum BMIInputMode: String, QuestionnaireOption {
        case weightAndHeight
        case bodyMassIndex = "bmi"

        static var system: URL? {
            codeSystem("bmi-input-mode")
        }

        var title: String {
            switch self {
            case .weightAndHeight: String(localized: "Weight and Height")
            case .bodyMassIndex: String(localized: "Body Mass Index")
            }
        }
    }

    /// The code system of an answer option type: Grove only exports choice options that belong to one.
    /// The server matches the options by their codes alone.
    static func codeSystem(_ name: String) -> URL? {
        URL(string: "https://myheartcounts.stanford.edu/fhir/CodeSystem/dashboardEntry/\(name)")
    }
}
