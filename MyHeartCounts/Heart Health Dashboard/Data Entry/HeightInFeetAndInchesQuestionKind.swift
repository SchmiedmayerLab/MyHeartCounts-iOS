//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveQuestionnaire
import GroveQuestionnaireFHIR
import GroveQuestionnaireUI
import HealthKit
import ModelsR4
import SwiftUI


/// The height, and the wheels that set it once the participant taps it, as ``HeightInputRow`` shows a height in feet.
private struct HeightInFeetAndInchesRow: View {
    /// The units, on the right of the row as the other number questions show theirs (e.g., "ft, in").
    private static let unit = [HKUnit.foot(), .inch()].map(\.mhcDisplayString).formatted(.list(type: .and, width: .narrow))

    let title: String
    /// The height in inches.
    @Binding var inches: Double?
    @State private var showsPicker = false

    var body: some View {
        HStack {
            if let valueDescription {
                Text(valueDescription)
            } else {
                // like the empty text field of a question in a single unit
                Text(title)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Text(Self.unit)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture {
            showsPicker.toggle()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueDescription ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("MHC:HeightRow")
        if showsPicker {
            // sets the height as soon as it appears: tapping the row is how the participant enters one
            HeightInputRow.FootPicker(quantity: quantity, limits: .init(feet: 3..<9, inches: 0..<12))
        }
    }

    private var valueDescription: String? {
        guard let height = quantity.wrappedValue else {
            return nil
        }
        let (feet, inches) = height.valuesForFeetAndInches()
        return String(localized: "\(feet)‘ \(Int(inches))“")
    }

    /// The height as the wheels set it, in whole inches, as the wheels offer no fractions.
    private var quantity: Binding<HKQuantity?> {
        Binding {
            inches.map { HKQuantity(unit: .inch(), doubleValue: $0) }
        } set: { newValue in
            inches = newValue.map { $0.doubleValue(for: .inch()).rounded() }
        }
    }
}


/// A height question answered in feet and inches, on the two picker wheels MHC's data entry uses for heights in feet.
///
/// FHIR has no item type for a length given in two units. The question is written into the FHIR `Questionnaire` as a plain
/// `quantity` item in inches (`[in_i]`), marked by an MHC `questionnaire-itemControl` code; a consumer that doesn't know the control
/// asks for the height in inches. The answer is the height in inches, which the server converts like any other quantity.
struct HeightInFeetAndInchesQuestionKind: QuestionKindDefinitionWithViewSupport, QuestionKindDefinitionWithFHIREncodingSupport {
    /// The UCUM code of the unit the answer is given in.
    static let unitCode = "[in_i]"
    private static let unitSystem = "http://unitsofmeasure.org"
    private static let itemControlSystem = "https://myheartcounts.stanford.edu/fhir/CodeSystem/item-control"
    private static let itemControlCode = "feet-and-inches"

    /// A height question.
    static func task(
        id: String,
        title: String,
        enabledCondition: GroveQuestionnaire.Questionnaire.Condition
    ) -> GroveQuestionnaire.Questionnaire.Task {
        GroveQuestionnaire.Questionnaire.Task(
            id: id,
            title: .init(title),
            kind: .custom(Self.self, config: .init()),
            enabledCondition: enabledCondition
        )
    }

    static func validate(
        response: QuestionnaireResponses.Response,
        for config: EmptyQuestionKindConfig
    ) -> QuestionnaireResponses.ResponseValidationResult {
        // the wheels offer only valid heights
        .ok
    }

    static func makeView(
        for task: GroveQuestionnaire.Questionnaire.Task,
        using config: EmptyQuestionKindConfig,
        response: Binding<QuestionnaireResponses.Response>
    ) -> some View {
        // MHC generates its questionnaires in the participant's language, so the base text is the one to show
        HeightInFeetAndInchesRow(title: task.title.base, inches: response.value.numberValue)
    }

    static func fhirItemType(for task: GroveQuestionnaire.Questionnaire.Task) throws -> QuestionnaireItemType {
        .quantity
    }

    static func fhirItemExtensions(for task: GroveQuestionnaire.Questionnaire.Task) throws -> [ModelsR4.Extension] {
        [
            ModelsR4.Extension(
                url: "http://hl7.org/fhir/StructureDefinition/questionnaire-itemControl",
                value: .codeableConcept(CodeableConcept(coding: [
                    Coding(code: itemControlCode.asFHIRStringPrimitive(), system: itemControlSystem.asFHIRURIPrimitive())
                ]))
            ),
            ModelsR4.Extension(
                // a quantity item names its unit as its single option; `questionnaire-unit` is for decimal and integer items
                url: "http://hl7.org/fhir/StructureDefinition/questionnaire-unitOption",
                value: .coding(Coding(
                    code: unitCode.asFHIRStringPrimitive(),
                    display: "in".asFHIRStringPrimitive(),
                    system: unitSystem.asFHIRURIPrimitive()
                ))
            )
        ]
    }

    static func toFHIR(
        _ response: QuestionnaireResponses.Response,
        for task: GroveQuestionnaire.Questionnaire.Task
    ) throws -> [QuestionnaireResponseItemAnswer] {
        guard let inches = response.value.numberValue else {
            return []
        }
        return [
            QuestionnaireResponseItemAnswer(value: .quantity(Quantity(
                code: unitCode.asFHIRStringPrimitive(),
                system: unitSystem.asFHIRURIPrimitive(),
                unit: "in".asFHIRStringPrimitive(),
                value: FHIRPrimitive(FHIRDecimal(Decimal(inches)))
            )))
        ]
    }
}
