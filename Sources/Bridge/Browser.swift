import Foundation

/// Only the browser supplies the current address. Inspect the page only after the site is allowed.
@MainActor enum Browser {
    static func run(_ action: String, _ a: JSON, _ c: Toolbox.Caller, _ hands: any Hands) async throws -> [Content] {
        let gate = c.gate
        let changed = Refusal("The page or its access changed. Please check again.")
        var approved: [String: SiteRule] = [:]
        func observe(_ step: String, _ request: JSON) async throws -> JSON {
            try gate.still(c.name, c.stamp)
            let reply = try await hands.chrome(step, request, still: check)
            try gate.still(c.name, c.stamp)
            guard case .text(let raw) = reply.first, let result = JSON.parse(Data(raw.utf8)) else { throw changed }
            return result
        }
        if action == "tabs" {
            let list = try await observe("tabs", [:])
            guard case .array(let rows) = list["tabs"] else { throw changed }
            let rules = try gate.siteRules(for: c.me)
            let lines = rows.compactMap { row -> String? in
                guard let address = row["url"].string, let site = Sites.origin(address),
                      rules[site] == .free, let tab = row["tab"].string,
                      let title = row["title"].string else { return nil }
                return "\(tab)  \(Plain.clean(title))  \(address)"
            }
            gate.done(c.name, "looked at your Chrome tabs")
            return [.text(lines.isEmpty ? "No shared tabs." : lines.joined(separator: "\n"))]
        }

        func allow(_ address: String) async throws {
            guard let site = Sites.origin(address) else { throw Refusal("Only web addresses can be used.") }
            if approved[site] != nil { return }
            let rule = gate.siteRule(site, for: c.me)
            guard rule != .never else { throw Refusal("This site is off limits.") }
            if rule != .free {
                try await c.pass(.ask("use \(site) in Chrome"), quote: site,
                                 note: rule == nil ? "Remember this site for this agent" : "Only this time", full: address)
                try check()
                guard gate.siteRule(site, for: c.me) == rule else { throw changed }
                if rule == nil { try gate.setSiteRule(.free, origin: site, for: c.me) }
            }
            approved[site] = rule ?? .free
        }
        @MainActor func check() throws {
            try gate.still(c.name, c.stamp)
            for (site, rule) in approved where gate.siteRule(site, for: c.me) != rule { throw changed }
        }

        let verbs = ["open": "opened a page in Chrome", "read": "read a page in Chrome", "press": "pressed a button in Chrome", "type": "typed in Chrome", "next": "moved forward in Chrome", "previous": "moved back in Chrome", "close": "closed a Chrome tab"]
        guard let verb = verbs[action] else { throw Refusal("Unknown Chrome action.") }
        let address: String
        if action == "open" {
            guard let url = a["url"].string else { throw Refusal("Which address?") }
            address = url
        } else {
            guard let tab = a["tab"].string, !tab.isEmpty else { throw Refusal("Which tab?") }
            let current = try await observe("address", ["tab": .string(tab)])
            guard let url = current["url"].string else { throw changed }
            address = url
        }
        try await allow(address)
        var request: [String: JSON] = ["url": .string(address), "tab": a["tab"], "agent": .string(c.name),
                                       "color": .string(c.me.color), "why": .string(Plain.clean(c.why, 80))]
        if action == "press" || action == "type" {
            let key = action == "press" ? "name" : "into"
            guard let wanted = a[key].string, !Plain.clean(wanted).isEmpty,
                  action != "type" || a["text"].string != nil else { throw Refusal("Give the control's name and any text to type.") }
            request[key] = .string(wanted)
            request["marker"] = .string(UUID().uuidString)
            try check()
            let found = try await observe("inspect", .object(request))
            guard let label = found["label"].string, !Plain.clean(label).isEmpty,
                  let link = found["link"].string else { throw changed }
            if !link.isEmpty { try await allow(link) }
            if action == "press", Toolbox.isFinal(Plain.clean(label, Plain.longest)) {
                try check()
                try await c.pass(.ask("press \"\(Plain.clean(label, 40))\" in Chrome"), quote: label,
                                 note: "This can't be taken back", full: [label, address, link].filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            request["label"] = .string(label)
            request["link"] = .string(link)
            if action == "type" { request["text"] = a["text"] }
        }
        try check()
        let result = try await hands.chrome(action, .object(request), still: check)
        try check()
        gate.done(c.name, verb, URL(string: address)?.host() ?? "")
        return result
    }
}
