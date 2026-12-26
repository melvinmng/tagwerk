import Foundation
import SwiftUI

/// A narrow set of metadata-backed controls. A field without a known wire format stays in Jira.
struct JiraRequiredField: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case choice, number, date, text, document }

    let id: String
    let name: String
    let kind: Kind
    let choices: [JiraChoice]

    init?(id: String, field: JiraJSON) {
        guard field["required"].flag == true, field["hasDefaultValue"].flag != true,
              field["operations"].values?.contains(.string("set")) == true else { return nil }
        let schema = field["schema"]
        let custom = id.range(of: #"^customfield_[0-9]+$"#, options: .regularExpression) != nil
        let type = schema["type"].text
        let customType = schema["custom"].text?.split(separator: ":").last.map(String.init)
        self.id = id
        name = field["name"].text ?? id
        var choices: [JiraChoice] = []
        if (id == "resolution" && type == "resolution") || (custom && type == "option" && customType != "cascadingselect") {
            var seen = Set<String>()
            for value in field["allowedValues"].values ?? [] {
                guard let id = value["id"].numericID, let name = value["name"].text ?? value["value"].text,
                      value["disabled"].flag != true, seen.insert(id).inserted else { continue }
                choices.append(JiraChoice(id: id, name: name))
            }
            guard !choices.isEmpty else { return nil }
            kind = .choice
        } else if custom && type == "number" {
            kind = .number
        } else if custom && type == "date" {
            kind = .date
        } else if custom && type == "string" && customType == "textfield" {
            kind = .text
        } else if (custom && type == "string" && customType == "textarea") || id == "environment" {
            kind = .document
        } else {
            return nil
        }
        self.choices = choices
    }

    private func value(_ input: String) throws -> JiraJSON {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw JiraFailure.required([name]) }
        switch kind {
        case .choice:
            guard choices.contains(where: { $0.id == value }) else { throw JiraFailure.changed }
            return .object(["id": .string(value)])
        case .number:
            let normalized = value.replacingOccurrences(of: ",", with: ".")
            guard normalized.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
                  let number = Double(normalized), number.isFinite else { throw JiraFailure.invalidInput }
            return .decimal(number)
        case .date:
            guard JiraRecord.day(value) != nil else { throw JiraFailure.invalidInput }
            return .string(value)
        case .text:
            guard value.count <= 255, !value.contains(where: \.isNewline) else { throw JiraFailure.invalidInput }
            return .string(value)
        case .document:
            return JiraDocument.make(input)
        }
    }

    /// Check again against freshly loaded metadata. Never pass through unrecognized field IDs or raw JSON.
    static func encode(_ inputs: [String: String], for fields: [Self]) throws -> [String: JiraJSON] {
        let keys = Set(fields.map(\.id))
        guard Set(inputs.keys).isSubset(of: keys) else { throw JiraFailure.changed }
        var result: [String: JiraJSON] = [:]
        for field in fields { result[field.id] = try field.value(inputs[field.id] ?? "") }
        return result
    }
}

struct JiraRequiredControls: View {
    let fields: [JiraRequiredField]
    @Binding var inputs: [String: String]

    var body: some View {
        ForEach(fields) { field in
            let value = Binding(get: { inputs[field.id] ?? "" }, set: { inputs[field.id] = $0 })
            Group {
                switch field.kind {
                case .choice:
                    Picker(selection: value) {
                        Text("Auswählen").tag("")
                        ForEach(field.choices) { option in Text(verbatim: option.name).tag(option.id) }
                    } label: { Text(verbatim: field.name) }
                case .number:
                    TextField(field.name, text: value).keyboardType(.numbersAndPunctuation).keyboardDoneButton()
                case .date:
                    TextField(field.name, text: value, prompt: Text("JJJJ-MM-TT")).keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled().keyboardDoneButton()
                case .text:
                    TextField(field.name, text: value)
                case .document:
                    TextField(field.name, text: value, axis: .vertical).lineLimit(2...6).keyboardDoneButton()
                }
            }
            .accessibilityLabel(Text(verbatim: field.name))
            .accessibilityIdentifier("jira.required." + field.id)
        }
    }
}
