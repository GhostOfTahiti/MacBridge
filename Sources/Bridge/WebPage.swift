import Foundation

/// Only the contents of the verified web area. No toolbar, autofill suggestions or field values.
package struct WebPage {
    package struct Control: Equatable {
        package let role, name, link, identifier: String
        package var field: Bool { Self.fields.contains(role) }
        package static let fields = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    }
    package private(set) var controls: [Control] = []
    private var text = ""
    package static let handoff = Refusal("Please finish this step in Chrome, then ask the agent to continue.")
    private static let privateWords = #"\b(pass(word|code|key)|sign[ -]?in|log[ -]?in|captcha|one[ -]?time|authentication|verify|verification|security.?code|credit.?card|card.?number|username|otp|pin|cvc|cvv|2fa|mfa|iban|payment)\b"#
    package static func check(_ words: String) throws {
        if words.range(of: privateWords, options: [.regularExpression, .caseInsensitive]) != nil { throw handoff }
    }
    package init() {}

    /// Returns true for a named control whose native handle should be retained.
    package mutating func add(_ role: String, _ subrole: String, _ name: String, otherNames: [String] = [], caption: String = "", link: String = "", identifier: String = "") throws -> Bool {
        guard subrole != "AXSecureTextField", role != "AXSecureTextField" else { throw Self.handoff }
        if role == "AXStaticText" {
            if name.range(of: #"verification code|one.time (password|code)|security code|verify you.re human|card number"#, options: [.regularExpression, .caseInsensitive]) != nil { throw Self.handoff }
            if text.count < 60_000 { text += name.prefix(60_000 - text.count) + "\n" }
            return false
        }
        let label = role == "AXButton" && !caption.isEmpty && caption != name ? name + " (" + caption + ")" : name
        let c = Control(role: role, name: label, link: link, identifier: identifier)
        if c.field { try Self.check(([name, identifier] + otherNames).joined(separator: " ")) }
        guard !name.isEmpty, label.count <= 500, c.field || ["AXLink", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSwitch", "AXTab"].contains(role) else { return false }
        controls.append(c)
        return true
    }
    package func find(_ name: String, field: Bool) throws -> Int {
        let want = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = controls.indices.filter { controls[$0].field == field && controls[$0].name.lowercased().contains(want) }
        let exact = matches.filter { controls[$0].name.lowercased() == want }
        let choices = exact.isEmpty ? matches : exact
        guard !want.isEmpty, choices.count == 1, let i = choices.first else { throw Refusal("Choose one visible control by its full name.") }
        let c = controls[i]
        // Chrome can omit the placeholder when a page supplies an accessibility label.
        // A name alone is insufficient to distinguish ordinary fields from verification prompts.
        if c.field && c.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Self.handoff }
        try Self.check(c.name + " " + c.link)
        guard c.role != "AXLink" || Sites.origin(c.link) != nil else { throw Refusal("Chrome didn’t show the link’s destination.") }
        return i
    }
    package var summary: String {
        func names(_ field: Bool) -> String { controls.filter { $0.field == field }.prefix(150).map(\.name).joined(separator: " | ") }
        return text + "\nButtons and links: " + names(false) + "\nFields: " + names(true)
    }
}
