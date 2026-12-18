//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FirebaseFirestore
import Foundation
import GroveFoundation
import GroveHealthKit
import HealthKit
import ModelsR4
import MyHeartCountsShared
import OSLog


/// A value the participant entered on the Heart Health Dashboard, as the questionnaire response they entered it through records it
/// (see ``DashboardEntryQuestionnaire``).
///
/// Built from the response rather than from the stats documents, so that it doesn't depend on where the server stores the values.
struct DashboardEntry: Identifiable, Hashable, Sendable {
    /// A value as the participant entered it, in the unit they entered it in.
    struct Value: Hashable, Sendable {
        let value: Double
        /// The unit's display string; `nil` for unitless values, such as a BMI.
        let unit: String?
    }

    /// What the participant entered.
    enum Measurement: Hashable, Sendable {
        case bloodPressure(systolic: Value, diastolic: Value)
        case bloodGlucose(Value, mealTime: DashboardEntryQuestionnaire.MealTime?)
        case hbA1c(Value)
        /// Weight and height; the height in feet and inches is two values.
        case weightAndHeight(weight: Value, height: [Value])
        case bodyMassIndex(Value)
        case ldlCholesterol(Value)
    }

    /// The questionnaire response's id, which is also the id of its Firestore document.
    let id: String
    /// The path of the questionnaire response's Firestore document.
    let documentPath: String
    let kind: DashboardEntryQuestionnaire.Kind
    /// The date the participant entered for the measurement.
    let date: Date
    let measurement: Measurement
}


// MARK: Reading Entries

extension DashboardEntry {
    enum ReadError: Error {
        /// The participant deleted the entry: the response stays as the record of what they entered, but stands for nothing.
        case enteredInError
        case unknownQuestionnaire
        case missingValue
    }

    /// Reads the entry from the questionnaire response the participant entered it through.
    init(_ response: QuestionnaireResponse, documentID: String, documentPath: String) throws(ReadError) {
        guard response.status.value != .enteredInError else {
            throw .enteredInError
        }
        guard let questionnaire = response.questionnaire?.value?.url,
              let kind = DashboardEntryQuestionnaire.Kind.allCases.first(where: { $0.url == questionnaire }) else {
            throw .unknownQuestionnaire
        }
        let answers = Answers(response.item ?? [])
        guard let date = answers.date(DashboardEntryQuestionnaire.LinkID.date)
            ?? (try? response.authored?.value?.asNSDate()) else {
            throw .missingValue
        }
        self.id = documentID
        self.documentPath = documentPath
        self.kind = kind
        self.date = date
        self.measurement = try Self.readMeasurement(of: kind, from: answers)
    }

    private static func readMeasurement( // swiftlint:disable:this cyclomatic_complexity
        of kind: DashboardEntryQuestionnaire.Kind,
        from answers: Answers
    ) throws(ReadError) -> Measurement {
        typealias LinkID = DashboardEntryQuestionnaire.LinkID
        switch kind {
        case .bloodPressure:
            guard let systolic = answers.value(LinkID.systolic), let diastolic = answers.value(LinkID.diastolic) else {
                throw .missingValue
            }
            return .bloodPressure(systolic: systolic, diastolic: diastolic)
        case .bloodGlucose:
            switch answers.code(LinkID.glucoseKind).flatMap(DashboardEntryQuestionnaire.GlucoseKind.init(rawValue:)) {
            case .reading:
                guard let value = answers.value(LinkID.glucose) else {
                    throw .missingValue
                }
                let mealTime = answers.code(LinkID.mealTime).flatMap(DashboardEntryQuestionnaire.MealTime.init(rawValue:))
                return .bloodGlucose(value, mealTime: mealTime)
            case .hbA1c:
                guard let value = answers.value(LinkID.hbA1c) else {
                    throw .missingValue
                }
                return .hbA1c(value)
            case nil:
                throw .missingValue
            }
        case .bodyMassIndex:
            switch answers.code(LinkID.bmiInputMode).flatMap(DashboardEntryQuestionnaire.BMIInputMode.init(rawValue:)) {
            case .bodyMassIndex:
                guard let bmi = answers.value(LinkID.bmi) else {
                    throw .missingValue
                }
                return .bodyMassIndex(bmi)
            case .weightAndHeight:
                guard let weight = answers.value(LinkID.weight), let height = answers.value(LinkID.height) else {
                    throw .missingValue
                }
                // a height entered in feet and inches is recorded in inches
                let isInFeetAndInches = answers.unitCode(LinkID.height) == HeightInFeetAndInchesQuestionKind.unitCode
                return .weightAndHeight(weight: weight, height: isInFeetAndInches ? feetAndInches(height.value) : [height])
            case nil:
                throw .missingValue
            }
        case .bloodLipids:
            guard let value = answers.value(LinkID.ldl) else {
                throw .missingValue
            }
            return .ldlCholesterol(value)
        }
    }

    /// A height in inches, as the feet and inches the participant entered it in.
    private static func feetAndInches(_ inches: Double) -> [Value] {
        let (feet, inches) = HKQuantity(unit: .inch(), doubleValue: inches).valuesForFeetAndInches()
        return [Value(value: Double(feet), unit: "ft"), Value(value: inches, unit: "in")]
    }
}


extension DashboardEntry {
    /// The answers of a questionnaire response, by linkId; the entry questionnaires nest their questions in a group.
    private struct Answers {
        private var answers: [String: QuestionnaireResponseItemAnswer.ValueX] = [:]

        init(_ items: [QuestionnaireResponseItem]) {
            collect(items)
        }

        private mutating func collect(_ items: [QuestionnaireResponseItem]) {
            for item in items {
                if let linkID = item.linkId.value?.string, let value = item.answer?.first?.value {
                    answers[linkID] = value
                }
                collect(item.item ?? [])
                for answer in item.answer ?? [] {
                    collect(answer.item ?? [])
                }
            }
        }

        func value(_ linkID: String) -> Value? {
            switch answers[linkID] {
            case .quantity(let quantity):
                guard let value = quantity.value?.value?.decimal else {
                    return nil
                }
                return Value(value: Double(value), unit: (quantity.unit ?? quantity.code)?.value?.string)
            case .decimal(let value):
                return value.value.map { Value(value: Double($0.decimal), unit: nil) }
            case .integer(let value):
                return value.value.map { Value(value: Double($0.integer), unit: nil) }
            default:
                return nil
            }
        }

        /// The UCUM code of a quantity answer's unit.
        func unitCode(_ linkID: String) -> String? {
            guard case .quantity(let quantity) = answers[linkID] else {
                return nil
            }
            return quantity.code?.value?.string
        }

        func code(_ linkID: String) -> String? {
            guard case .coding(let coding) = answers[linkID] else {
                return nil
            }
            return coding.code?.value?.string
        }

        func date(_ linkID: String) -> Date? {
            guard case .dateTime(let dateTime) = answers[linkID] else {
                return nil
            }
            return try? dateTime.value?.asNSDate()
        }
    }

    /// Reads the participant's dashboard entries from their questionnaire responses; skips the entries they deleted.
    struct FirestoreDecoder: MyHeartCountsShared.ValueTransformer {
        func transform(_ input: QueryDocumentSnapshot) throws -> DashboardEntry {
            try DashboardEntry(
                input.data(as: QuestionnaireResponse.self),
                documentID: input.documentID,
                documentPath: input.reference.path
            )
        }
    }
}


extension DashboardEntryQuestionnaire.Kind {
    /// The values of the `questionnaire` field of the Firestore documents of this kind's questionnaire responses, in any version
    /// of the questionnaire.
    var canonicalRange: ClosedRange<String> {
        // a canonical is the URL, optionally followed by `|` and the version
        url.absoluteString...(url.absoluteString + "|\u{F8FF}")
    }
}


// MARK: Deleting Entries

extension DashboardEntry {
    private static let logger = Logger(category: .init("DashboardEntry"))

    /// The FHIR `QuestionnaireResponse.status` that marks the participant's deletion of an entry.
    static let deletedResponseStatus = QuestionnaireResponseStatus.enteredInError

    /// Deletes the entry: from the dashboard, and from the Health app.
    ///
    /// The questionnaire response stays, as the record of what the participant entered, but is marked `entered-in-error`;
    /// the server then removes what it extracted from the response. This doesn't depend on the Health app: the entry is deleted
    /// even if the participant already deleted its samples there, or MHC may no longer change them.
    @MainActor
    func delete(from healthStore: HKHealthStore) async {
        // Like the upload of a response, the update waits in Firestore's local queue until it reaches the server.
        Firestore.firestore().document(documentPath).updateData(
            ["status": Self.deletedResponseStatus.rawValue]
        ) { error in
            if let error {
                Self.logger.error("Unable to mark the questionnaire response of a dashboard entry entered-in-error: \(error)")
            }
        }
        await deleteHealthKitSamples(from: healthStore)
    }

    /// Deletes the samples MHC saved into the Health app for the entry, if any: those that carry the questionnaire response's id.
    @MainActor
    private func deleteHealthKitSamples(from healthStore: HKHealthStore) async {
        guard HKHealthStore.isHealthDataAvailable() else {
            return
        }
        // MHC may only delete samples it saved itself
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKObject.questionnaireResponseIDMetadataKey, allowedValues: [id]),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
        let memberTypes = kind.healthKitTypes.filter { healthStore.authorizationStatus(for: $0) == .sharingAuthorized }
        var types: [HKObjectType] = memberTypes
        if kind == .bloodPressure, memberTypes.count == kind.healthKitTypes.count {
            // A correlation and its members carry the response id alike; deleting a correlation needs access to its members' types.
            types.insert(SampleType.bloodPressure.hkSampleType, at: 0)
        }
        for type in types {
            do {
                _ = try await healthStore.deleteObjects(of: type, predicate: predicate)
            } catch {
                Self.logger.error("Unable to delete the \(type.identifier) samples of a dashboard entry: \(error)")
            }
        }
    }
}
