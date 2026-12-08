//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveValidation
import GroveViews
import SwiftUI


enum UKPostcode {
    /// Returns the postcode in its canonical form (uppercase, a single space before the inward code), or `nil` if the input isn't a valid UK postcode.
    static func normalized(_ input: String) -> String? {
        let compact = input.replacing(/\s/, with: "").uppercased()
        guard compact.wholeMatch(of: /[A-Z]{1,2}[0-9][A-Z0-9]?[0-9][A-Z]{2}/) != nil || compact == "GIR0AA" else {
            return nil
        }
        return "\(compact.dropLast(3)) \(compact.suffix(3))"
    }
}


struct UKPostcodeTextField: View {
    @Binding private var value: String
    @State private var rawText: String

    var body: some View {
        VerifiableTextField(text: $rawText, type: .text) {
            Text("Postcode")
        }
        .textContentType(.postalCode)
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .validate(input: rawText, rules: [.ukPostcode])
        .onChange(of: rawText) { _, newText in
            // We check the text itself, not the validation engine's result: the engine debounces its result,
            // and its arrival doesn't update this view. Invalid text keeps the last saved postcode.
            if let newValue = Self.parse(newText), newValue != value {
                value = newValue
            }
        }
        .onChange(of: value) { _, newValue in
            // The value also changes from outside the field, e.g. when the form loads the saved demographics.
            if Self.parse(rawText) != newValue {
                rawText = newValue
            }
        }
        .accessibilityIdentifier("Demographics:Postcode")
    }

    init(value: Binding<String>) {
        _value = value
        _rawText = .init(initialValue: value.wrappedValue)
    }

    /// The value the text stands for, or `nil` if the text isn't a valid postcode.
    private static func parse(_ text: String) -> String? {
        text.isEmpty ? "" : UKPostcode.normalized(text)
    }
}


extension ValidationRule {
    static let ukPostcode = ValidationRule(
        rule: { input in
            input.isEmpty || UKPostcode.normalized(input) != nil
        },
        message: "Not a valid UK postcode"
    )
}
