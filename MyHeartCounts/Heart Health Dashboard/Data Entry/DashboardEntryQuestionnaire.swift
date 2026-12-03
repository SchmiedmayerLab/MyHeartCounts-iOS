//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveHealthKit
import GroveQuestionnaire
import HealthKit
import MyHeartCountsShared


/// A questionnaire through which the participant enters a value on the Heart Health Dashboard, generated in the participant's units.
///
/// The app uploads the response like any other questionnaire response. The server then extracts the entered values from it:
/// blood pressure, blood glucose readings, weight, height, and BMI into the stats documents, and LDL cholesterol and HbA1c
/// into `HealthObservations_*` documents. The dashboard reads them from there, on iOS and on Android alike.
///
/// Values of HealthKit types are also saved into the Health app (see ``healthKitSamples(from:questionnaireResponseID:)``).
/// These samples carry the response's id under ``HKObject/questionnaireResponseIDMetadataKey``, which makes
/// ``HealthKitStatsCalculator`` skip them: the server already writes their stats entries.
///
/// - Important: The questionnaire URLs, linkIds, answer codes, and unit codes are a contract with the server
///   (`DashboardEntryQuestionnaireResponseService` in MyHeartCounts-Firebase). Change them only together with it.
struct DashboardEntryQuestionnaire {
    enum Kind: String, CaseIterable, Sendable {
        case bloodPressure
        case bloodGlucose
        case bodyMassIndex
        case bloodLipids

        /// The questionnaire's canonical URL, by which the server recognizes its responses.
        var url: URL {
            // swiftlint:disable:next force_unwrapping
            URL(string: "https://myheartcounts.stanford.edu/fhir/survey/dashboardEntry/\(rawValue)")!
        }

        /// The HealthKit types MHC needs write access to, to save the entered values into the Health app.
        var healthKitTypes: [HKSampleType] {
            switch self {
            case .bloodPressure:
                // a correlation can't be authorized itself; saving it requires access to its members' types
                [SampleType.bloodPressureSystolic.hkSampleType, SampleType.bloodPressureDiastolic.hkSampleType]
            case .bloodGlucose:
                [SampleType.bloodGlucose.hkSampleType]
            case .bodyMassIndex:
                [SampleType.bodyMassIndex.hkSampleType, SampleType.bodyMass.hkSampleType, SampleType.height.hkSampleType]
            case .bloodLipids:
                []
            }
        }

        fileprivate var title: String {
            switch self {
            case .bloodPressure:
                String(localized: "Enter Blood Pressure")
            case .bloodGlucose:
                String(localized: "Enter Blood Glucose")
            case .bodyMassIndex:
                String(localized: "Enter BMI")
            case .bloodLipids:
                String(localized: "Enter \(String(localized: CustomQuantitySampleType.bloodLipids.displayTitle))")
            }
        }
    }

    /// Bumped whenever the questionnaires change in a way the server needs to know about.
    static let version = "1.0.0"

    let kind: Kind
    let questionnaire: GroveQuestionnaire.Questionnaire
    private let questions: Questions
    /// Whether the questionnaire asks whether to save the entered values into the Health app (for some of its answers, at least).
    private let asksToSaveToHealthApp: Bool

    /// The calendar the questionnaire's dates are in, which its sheet's date pickers must use as well.
    ///
    /// Always Gregorian: Grove writes a date answer's components into the FHIR response as Gregorian ones.
    var calendar: Calendar {
        questions.calendar
    }

    /// - parameter writeAccess: Whether MHC may save samples of the given HealthKit types into the Health app.
    init(
        _ kind: Kind,
        writeAccess: (_ types: [HKSampleType]) -> HealthWriteAccess,
        now: Date = .now,
        calendar: Calendar = .gregorianInCurrentTimeZone
    ) {
        let questions = Questions(now: now, calendar: calendar)
        let healthApp = questions.healthAppComponents(of: kind, writeAccess: writeAccess)
        self.kind = kind
        self.questions = questions
        self.asksToSaveToHealthApp = healthApp.asksToSaveToHealthApp
        let components = questions.components(of: kind) + healthApp.components
        // a single page, which mirrors a FHIR group named after it
        let section = GroveQuestionnaire.Questionnaire.Section(
            id: "entry",
            tasks: components.flatMap { $0._makeTasks() },
            fhirGroupId: "entry"
        )
        self.questionnaire = GroveQuestionnaire.Questionnaire(
            url: kind.url,
            version: Self.version,
            language: Bundle.main.preferredLocalizations.first ?? "en",
            title: kind.title
        ) {
            section
        }
    }
    
    
    /// Whether to save the entered values into the Health app as well: unless the participant answered No.
    ///
    /// Without that answer (the questionnaire doesn't ask, as MHC may not save some of the types there), saving still
    /// checks the actual samples' types, and puts them into the upload queue instead if MHC may not save them.
    func savesToHealthApp(_ responses: QuestionnaireResponses) -> Bool {
        guard asksToSaveToHealthApp else {
            return true
        }
        return responses[questions.saveToHealthApp] ?? true
    }

    /// The HealthKit samples the entered values are saved as, in the Health app; empty if the values have no HealthKit type.
    ///
    /// - parameter questionnaireResponseID: The id of the uploaded questionnaire response, recorded in each sample's metadata.
    func healthKitSamples(from responses: QuestionnaireResponses, questionnaireResponseID: String) -> [HKSample] {
        let factory = SampleFactory(
            date: responses[questions.date].flatMap { questions.calendar.date(from: $0) } ?? .now,
            timeZone: questions.calendar.timeZone,
            questionnaireResponseID: questionnaireResponseID
        )
        return switch kind {
        case .bloodPressure: bloodPressureSamples(from: responses, factory: factory)
        case .bloodGlucose: bloodGlucoseSamples(from: responses, factory: factory)
        case .bodyMassIndex: bodyMassIndexSamples(from: responses, factory: factory)
        case .bloodLipids: []
        }
    }
    
    private func bloodPressureSamples(from responses: QuestionnaireResponses, factory: SampleFactory) -> [HKSample] {
        guard let systolic = responses[questions.systolic], let diastolic = responses[questions.diastolic] else {
            return []
        }
        let correlation = HKCorrelation(
            type: SampleType.bloodPressure.hkSampleType,
            start: factory.date,
            end: factory.date,
            objects: [
                factory.sample(.bloodPressureSystolic, unit: .millimeterOfMercury(), value: systolic),
                factory.sample(.bloodPressureDiastolic, unit: .millimeterOfMercury(), value: diastolic)
            ],
            metadata: factory.metadata
        )
        return [correlation]
    }
    
    private func bloodGlucoseSamples(from responses: QuestionnaireResponses, factory: SampleFactory) -> [HKSample] {
        // HbA1c values have no HealthKit type
        guard responses[questions.glucoseKind] == .reading, let value = responses[questions.glucose] else {
            return []
        }
        let mealTime: HKBloodGlucoseMealTime? = switch responses[questions.mealTime] {
        case .beforeMeal: .preprandial
        case .afterMeal: .postprandial
        case nil: nil
        }
        return [
            factory.sample(
                .bloodGlucose,
                unit: questions.glucoseUnit,
                value: value,
                extraMetadata: mealTime.map { [HKMetadataKeyBloodGlucoseMealTime: $0.rawValue] } ?? [:]
            )
        ]
    }
    
    private func bodyMassIndexSamples(from responses: QuestionnaireResponses, factory: SampleFactory) -> [HKSample] {
        switch responses[questions.bmiInputMode] {
        case .bodyMassIndex:
            guard let bmi = responses[questions.bmi] else {
                return []
            }
            return [factory.sample(.bodyMassIndex, unit: .count(), value: bmi)]
        case .weightAndHeight:
            guard let weight = responses[questions.weight], let height = enteredHeight(in: responses) else {
                return []
            }
            let weightQuantity = HKQuantity(unit: questions.weightUnit, doubleValue: weight)
            let bmi = weightQuantity.doubleValue(for: .gramUnit(with: .kilo)) / pow(height.doubleValue(for: .meter()), 2)
            let centimeters = HKUnit.meterUnit(with: .centi)
            return [
                factory.sample(.bodyMassIndex, unit: .count(), value: bmi),
                factory.sample(.bodyMass, unit: questions.weightUnit, value: weight),
                factory.sample(.height, unit: centimeters, value: height.doubleValue(for: centimeters))
            ]
        case nil:
            return []
        }
    }
    
    private func enteredHeight(in responses: QuestionnaireResponses) -> HKQuantity? {
        if questions.asksHeightInFeetAndInches {
            guard let feet = responses[questions.heightFeet] else {
                return nil
            }
            let inches = feet * 12 + (responses[questions.heightInches] ?? 0)
            return HKQuantity(unit: .inch(), doubleValue: inches)
        } else {
            return responses[questions.height].map { HKQuantity(unit: questions.heightUnit, doubleValue: $0) }
        }
    }
}


extension DashboardEntryQuestionnaire {
    /// Makes the HealthKit samples of one entry.
    private struct SampleFactory {
        let date: Date
        /// The participant typed the values in, and the questionnaire's date picker reads the entered time in the current time zone.
        /// A blood pressure correlation and its members must state the same zone, or HealthKit may silently drop the correlation
        /// (FB25571287).
        let metadata: [String: Any]
        
        init(date: Date, timeZone: TimeZone, questionnaireResponseID: String) {
            self.date = date
            self.metadata = [
                HKMetadataKeyTimeZone: timeZone.identifier,
                HKMetadataKeyWasUserEntered: true,
                HKObject.questionnaireResponseIDMetadataKey: questionnaireResponseID
            ]
        }
        
        func sample(
            _ sampleType: SampleType<HKQuantitySample>,
            unit: HKUnit,
            value: Double,
            extraMetadata: [String: Any] = [:]
        ) -> HKQuantitySample {
            HKQuantitySample(
                type: sampleType.hkSampleType,
                quantity: HKQuantity(unit: unit, doubleValue: value),
                start: date,
                end: date,
                metadata: metadata.merging(extraMetadata) { $1 }
            )
        }
    }
}


// MARK: Questions

extension DashboardEntryQuestionnaire {
    /// The questions' linkIds, which the server reads the answers by.
    enum LinkID {
        static let date = "date"
        static let saveToHealthApp = "save-to-health-app"
        static let healthAppNotice = "health-app-notice"
        static let systolic = "systolic"
        static let diastolic = "diastolic"
        static let glucoseKind = "glucose-kind"
        static let glucose = "glucose"
        static let mealTime = "meal-time"
        static let hbA1c = "hba1c"
        static let bmiInputMode = "bmi-input-mode"
        static let weight = "weight"
        static let height = "height"
        static let heightFeet = "height-feet"
        static let heightInches = "height-inches"
        static let bmi = "bmi"
        static let ldl = "ldl"
    }

    /// What the participant enters on the blood glucose tile.
    enum GlucoseKind: String, QuestionnaireOption {
        case reading
        case hbA1c = "hba1c"

        var title: String {
            switch self {
            case .reading: String(localized: "Blood Glucose Reading")
            case .hbA1c: String(localized: "HbA1c")
            }
        }
        
        fileprivate var explanation: String {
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

        var title: String {
            switch self {
            case .weightAndHeight: String(localized: "Weight and Height")
            case .bodyMassIndex: String(localized: "Body Mass Index")
            }
        }
    }


    /// All questions of the dashboard entry questionnaires; each questionnaire asks some of them.
    private struct Questions {
        /// The UCUM codes of the units ``ucumCode(for:)`` doesn't spell like HealthKit.
        private static let ucumCodes: [HKUnit: String] = [
            .millimeterOfMercury(): "mm[Hg]",
            .bloodGlucoseMillimolesPerLiter: "mmol/L",
            .pound(): "[lb_av]",
            .foot(): "[ft_i]",
            .inch(): "[in_i]"
        ]
        
        let calendar: Calendar
        let glucoseUnit: HKUnit
        let weightUnit: HKUnit
        let heightUnit: HKUnit

        let date: DateQuestion
        let saveToHealthApp: BooleanQuestion
        /// Replaces ``saveToHealthApp`` when MHC may not save the values into the Health app.
        let healthAppNotice: Instruction
        let systolic: NumberQuestion
        let diastolic: NumberQuestion
        let glucoseKind: ChoiceQuestion<GlucoseKind>
        let glucose: NumberQuestion
        let mealTime: ChoiceQuestion<MealTime>
        let hbA1c: NumberQuestion
        let bmiInputMode: ChoiceQuestion<BMIInputMode>
        let weight: NumberQuestion
        let height: NumberQuestion
        let heightFeet: NumberQuestion
        let heightInches: NumberQuestion
        let bmi: NumberQuestion
        let ldl: NumberQuestion

        /// Whether the height is entered in feet and inches, rather than a single metric value.
        var asksHeightInFeetAndInches: Bool {
            heightUnit == .foot()
        }
        
        init(now: Date, calendar: Calendar) { // swiftlint:disable:this function_body_length
            self.calendar = calendar
            glucoseUnit = MHCQuantitySampleType.healthKit(.bloodGlucose).displayUnit
            weightUnit = switch LaunchOptions.launchOptions[.weightInputUnitOverride] {
            case .none: MHCQuantitySampleType.healthKit(.bodyMass).displayUnit
            case .kg: .gramUnit(with: .kilo)
            case .lbs: .pound()
            }
            heightUnit = switch LaunchOptions.launchOptions[.heightInputUnitOverride] {
            case .none: SampleType.height.displayUnit
            case .cm: .meterUnit(with: .centi)
            case .feet: .foot()
            }
            let hbA1cUnit = MHCQuantitySampleType.custom(.hbA1c).displayUnit

            date = DateQuestion.dateTime(LinkID.date, String(localized: "Date"))
                .initialValue(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now))
            saveToHealthApp = BooleanQuestion(LinkID.saveToHealthApp, String(localized: "Save to the Health App"))
                .initialValue(true)
                .optional()
                .help(String(localized: "What you enter always appears on your dashboard and is shared with the study."))
            healthAppNotice = Instruction(
                LinkID.healthAppNotice,
                String(localized: "My Heart Counts isn't allowed to save this data in the Health app. What you enter here still appears on your dashboard and is shared with the study. You can change this in the iOS Settings app, under Privacy & Security → Health → My Heart Counts.") // swiftlint:disable:this line_length
            )

            systolic = Self.quantity(LinkID.systolic, .healthKit(.bloodPressureSystolic), unit: .millimeterOfMercury())
            diastolic = Self.quantity(LinkID.diastolic, .healthKit(.bloodPressureDiastolic), unit: .millimeterOfMercury())

            let glucoseKind = ChoiceQuestion<GlucoseKind>(LinkID.glucoseKind, String(localized: "What would you like to enter?"))
                .help(GlucoseKind.allCases.map { "\($0.title): \($0.explanation)" }.joined(separator: "\n"))
            self.glucoseKind = glucoseKind
            glucose = Self.quantity(LinkID.glucose, .healthKit(.bloodGlucose), unit: glucoseUnit)
                .enabledWhen(glucoseKind.selected(.reading))
            mealTime = ChoiceQuestion<MealTime>(LinkID.mealTime, String(localized: "Meal Time"))
                .optional()
                .enabledWhen(glucoseKind.selected(.reading))
            hbA1c = Self.quantity(LinkID.hbA1c, .custom(.hbA1c), unit: hbA1cUnit)
                .enabledWhen(glucoseKind.selected(.hbA1c))

            let bmiInputMode = ChoiceQuestion<BMIInputMode>(LinkID.bmiInputMode, String(localized: "What would you like to enter?"))
                .initialValue(.weightAndHeight)
            self.bmiInputMode = bmiInputMode
            weight = Self.quantity(LinkID.weight, .healthKit(.bodyMass), unit: weightUnit)
                .enabledWhen(bmiInputMode.selected(.weightAndHeight))
            height = Self.quantity(LinkID.height, .healthKit(.height), unit: heightUnit)
                .enabledWhen(bmiInputMode.selected(.weightAndHeight))
            heightFeet = NumberQuestion.quantity(LinkID.heightFeet, String(localized: "Height"), unit: "[ft_i]", display: "ft")
                .range(3...8)
                .enabledWhen(bmiInputMode.selected(.weightAndHeight))
            heightInches = NumberQuestion.quantity(LinkID.heightInches, String(localized: "Height"), unit: "[in_i]", display: "in")
                .range(0...11.9)
                .optional()
                .enabledWhen(bmiInputMode.selected(.weightAndHeight))
            bmi = Self.quantity(LinkID.bmi, .healthKit(.bodyMassIndex), unit: .count())
                .enabledWhen(bmiInputMode.selected(.bodyMassIndex))

            ldl = Self.quantity(LinkID.ldl, .custom(.bloodLipids), unit: CustomQuantitySampleType.bloodLipids.displayUnit)
        }

        /// A question for a value of `sampleType`, in `unit`, accepting the values the sample type's input limits allow.
        private static func quantity(_ linkID: String, _ sampleType: MHCQuantitySampleType, unit: HKUnit) -> NumberQuestion {
            let question = if unit == .count() {
                NumberQuestion(linkID, sampleType.displayTitle)
            } else {
                NumberQuestion.quantity(linkID, sampleType.displayTitle, unit: ucumCode(for: unit), display: unit.mhcDisplayString)
            }
            guard let limits = sampleType.inputLimits(in: unit) else {
                return question
            }
            return question.range(limits.lowerBound...limits.upperBound)
        }

        /// The UCUM code the server reads a quantity's unit by.
        static func ucumCode(for unit: HKUnit) -> String {
            // mg/dL, %, mmol/mol, kg, cm, and m are spelled the same in UCUM
            ucumCodes[unit] ?? unit.unitString
        }

        /// The questions a questionnaire asks about the measurement, in order.
        func components(of kind: Kind) -> [any QuestionnaireComponent] {
            let measurement: [any QuestionnaireComponent] = switch kind {
            case .bloodPressure:
                [systolic, diastolic]
            case .bloodGlucose:
                [glucoseKind, glucose, mealTime, hbA1c]
            case .bodyMassIndex:
                asksHeightInFeetAndInches ? [bmiInputMode, weight, heightFeet, heightInches, bmi] : [bmiInputMode, weight, height, bmi]
            case .bloodLipids:
                [ldl]
            }
            return [date] + measurement
        }

        /// What a questionnaire says about the Health app, after the measurement: it asks whether to save the values there,
        /// or, where MHC may not save their types, says that it won't.
        func healthAppComponents(
            of kind: Kind,
            writeAccess: ([HKSampleType]) -> HealthWriteAccess
        ) -> (components: [any QuestionnaireComponent], asksToSaveToHealthApp: Bool) {
            var asksToSaveToHealthApp = false
            func component(
                for types: [HKSampleType],
                when condition: GroveQuestionnaire.Questionnaire.Condition? = nil
            ) -> any QuestionnaireComponent {
                guard writeAccess(types) != .denied else {
                    return condition.map { healthAppNotice.enabledWhen($0) } ?? healthAppNotice
                }
                asksToSaveToHealthApp = true
                return condition.map { saveToHealthApp.enabledWhen($0) } ?? saveToHealthApp
            }
            let components: [any QuestionnaireComponent] = switch kind {
            case .bloodPressure:
                [component(for: kind.healthKitTypes)]
            case .bloodGlucose:
                // HbA1c values have no HealthKit type
                [component(for: kind.healthKitTypes, when: glucoseKind.selected(.reading))]
            case .bodyMassIndex where writeAccess(kind.healthKitTypes) == .denied
                    && writeAccess([SampleType.bodyMassIndex.hkSampleType]) != .denied:
                // a directly entered BMI needs access to the BMI type only, so only weight-and-height entries get the notice
                // (each item may appear only once, so this split applies only when the two modes differ)
                [
                    component(for: [SampleType.bodyMassIndex.hkSampleType], when: bmiInputMode.selected(.bodyMassIndex)),
                    component(for: kind.healthKitTypes, when: bmiInputMode.selected(.weightAndHeight))
                ]
            case .bodyMassIndex:
                [component(for: kind.healthKitTypes)]
            case .bloodLipids:
                []
            }
            return (components, asksToSaveToHealthApp)
        }
    }
}
