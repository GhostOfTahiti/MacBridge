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

extension WebPage {
    package static let chromeScript = #"""
    function run(argv) {
      const a = JSON.parse(argv[0]), c = Application('Google Chrome');
      try {
        const open = [];
        c.windows().forEach((w) => { if (w.mode() === 'normal') w.tabs().forEach((t, i) => open.push({ w, t, i, id: w.id() + '-' + t.id() })); });
        if (a.action === 'tabs') return JSON.stringify({ tabs: open.map(o => {
          const url = o.t.url(), title = o.t.title();
          return url === o.t.url() ? { tab: o.id, title, url } : null;
        }).filter(Boolean) });
        if (a.action === 'open') {
          let w = c.windows().find(x => x.mode() === 'normal');
          if (!w) { c.Window().make(); w = c.windows().find(x => x.mode() === 'normal'); }
          const was = w.activeTab().id(), before = w.tabs().map(t => t.id());
          w.tabs.push(c.Tab({ url: a.url }));
          const added = w.tabs().filter(t => !before.includes(t.id()));
          if (added.length !== 1) return JSON.stringify({ error: 'Chrome opened the page but its tab could not be identified.' });
          const prior = w.tabs().findIndex(t => t.id() === was);
          if (prior >= 0 && w.activeTab().id() === added[0].id()) w.activeTabIndex = prior + 1;
          return JSON.stringify({ say: 'Opened. Tab ' + w.id() + '-' + added[0].id() });
        }
        const o = open.find((x) => x.id === a.tab);
        if (a.action === 'restore') {
          const prior = open.find(x => x.id === a.previous);
          if (o && prior && o.w.id() === prior.w.id() && !c.frontmost() &&
              o.w.id() + '-' + o.w.activeTab().id() === a.tab &&
              o.w.id() + '-' + o.w.tabs()[prior.i]?.id() === a.previous)
            o.w.activeTabIndex = prior.i + 1;
          return '{}';
        }
        if (!o) return JSON.stringify({ error: 'There is no tab ' + a.tab + '. Use the action tabs.' });
        if (a.action === 'address') return JSON.stringify({ url: o.t.url() });
        const changed = JSON.stringify({ error: 'The page changed. Please check again.' });
        if (o.t.url() !== a.url || !/^https?:/.test(a.url)) return changed;
        if (a.action === 'close') { o.t.close(); return JSON.stringify({ say: 'Closed.' }); }
        if (a.action === 'select') {
          const previous = o.w.id() + '-' + o.w.activeTab().id();
          if (previous === a.tab) return '{}';
          if (c.frontmost()) return JSON.stringify({focus:true});
          if (o.w.id() + '-' + o.w.activeTab().id() !== previous || o.w.id() + '-' + o.w.tabs()[o.i]?.id() !== a.tab) return changed;
          o.w.activeTabIndex = o.i + 1;
          return JSON.stringify({previous});
        }
        const bounds = o.w.bounds(), title = o.t.title();
        if (o.w.id() + '-' + o.w.activeTab().id() !== a.tab || o.t.url() !== a.url) return changed;
        if (c.windows().some(w => {
          if (w.id() === o.w.id()) return false;
          const b = w.bounds();
          return ['x', 'y', 'width', 'height'].every(k => Math.abs(bounds[k] - b[k]) <= 1) && w.name() === title;
        })) return changed;
        return JSON.stringify({ x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, title });
      } catch (e) {
        return JSON.stringify({ error: 'Chrome could not complete that step.' });
      }
    }
    """#
}
