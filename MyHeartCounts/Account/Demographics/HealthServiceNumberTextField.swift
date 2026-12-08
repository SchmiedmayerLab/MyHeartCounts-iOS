//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveValidation
import GroveViews
import SwiftUI


/// A UK health service patient identifier, i.e. an NHS number or a CHI number.
protocol HealthServiceNumber: Codable, Hashable, Sendable {
    static var title: LocalizedStringResource { get }
    static var validationRule: ValidationRule { get }

    var stringValue: String { get }

    init(unchecked stringValue: String)

    /// Creates a number from user input, without its spaces and hyphens, or returns `nil` if the input isn't a valid number.
    init?(validating input: String)
}


struct HealthServiceNumberTextField<Number: HealthServiceNumber>: View {
    @Binding private var value: Number
    @State private var rawText: String

    var body: some View {
        VerifiableTextField(text: $rawText, type: .text) {
            Text(Number.title)
        }
        .keyboardType(.numberPad)
        .validate(input: rawText, rules: [Number.validationRule])
        .onChange(of: rawText) { _, newText in
            // We check the text itself, not the validation engine's result: the engine debounces its result,
            // and its arrival doesn't update this view. Invalid text keeps the last saved number.
            if let newValue = Self.parse(newText), newValue != value {
                value = newValue
            }
        }
        .onChange(of: value) { _, newValue in
            // The value also changes from outside the field, e.g. when the form loads the saved demographics.
            if Self.parse(rawText) != newValue {
                rawText = newValue.stringValue
            }
        }
        .accessibilityIdentifier("Demographics:\(Number.self)")
    }

    init(value: Binding<Number>) {
        _value = value
        _rawText = .init(initialValue: value.wrappedValue.stringValue)
    }

    /// The value the text stands for, or `nil` if the text isn't a valid number.
    private static func parse(_ text: String) -> Number? {
        text.isEmpty ? Number(unchecked: "") : Number(validating: text)
    }
}
