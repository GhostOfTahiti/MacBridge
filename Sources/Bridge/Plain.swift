import Foundation

/// Turns commands into words that someone who doesn't code can judge.
enum Plain {
    /// Finishes "<agent> wants to …" for a command that needs to go outside the wall.
    static func outside(_ command: String, place: String) -> String {
        let c = command.lowercased()
        func has(_ pattern: String) -> Bool { c.range(of: pattern, options: .regularExpression) != nil }
        func after(_ pattern: String) -> String? {
            guard let r = command.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
            return command[r.upperBound...].split(whereSeparator: \.isWhitespace).first { !$0.hasPrefix("-") }.map(String.init)
        }
        if has(#"\bgit\b.*\bpush\b.*(--force|-f\b)"#) { return "overwrite \(place)'s history on GitHub" }
        if has(#"\bgit\b.*\bpush\b"#) { return "send \(place) to GitHub" }
        if has(#"\b(npm|pnpm|yarn|cargo)\s+publish\b"#) || has(#"\btwine\s+upload\b"#) { return "publish \(place) for everyone" }
        if has(#"\bgh\s+(repo|release|pr|issue)\s+(create|delete|merge|edit)"#) { return "change something on GitHub" }
        if has(#"\bbrew\s+(install|upgrade|uninstall)\b"#) { return "install \(after(#"\bbrew\s+\w+"#) ?? "something") for your whole Mac" }
        if has(#"\bnpm\s+(i|install)\s+(-g|--global)"#) { return "install \(after(#"(-g|--global)"#) ?? "something") for your whole Mac" }
        if has(#"\b(osascript|open)\b"#) { return "control apps with a script" }
        if has(#"\b(rm|unlink|shred)\b"#) { return "delete things outside its folders" }
        if has(#"\b(defaults|launchctl|systemsetup|csrutil|spctl|tccutil)\b"#) { return "change your Mac's settings" }
        if has(#"\b(ssh|scp|rsync)\b"#) { return "connect to another computer" }
        if has(#"\b(xcodebuild|codesign|swift)\b"#) { return "build \(place) with your Mac's tools" }
        return "run a command outside its folders"
    }

    static let noWall = "This runs without the wall. It can read, change and delete anything you can on this Mac, and go online."
    /// More than this can't be read properly, so it can't be allowed either.
    static let longest = 20_000

    /// All of a text, exactly as it will be used. Characters that would hide or reorder something are written out, such as ⟨U+202E⟩.
    static func shown(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            let odd = switch u.properties.generalCategory { case .control: u != "\n" && u != "\t"; case .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: true; case .spaceSeparator: u != " "; default: u.properties.isDefaultIgnorableCodePoint && u.value != 0xFE0F || u.value == 0x2800 }
            if odd { out.append(contentsOf: "⟨U+\(String(format: "%04X", u.value))⟩".unicodeScalars) } else { out.append(u) }
        }
        return String(out)
    }

    /// Text from an agent, made safe to show in a request: one line, no hidden characters, not too long.
    static func clean(_ s: String, _ limit: Int = 160) -> String {
        let bad = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2060}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}"))
        let one = String(String.UnicodeScalarView(s.unicodeScalars.map { $0 == "\n" || $0 == "\t" ? " " : $0 }.filter { !bad.contains($0) })).trimmingCharacters(in: .whitespaces)
        return one.count > limit ? one.prefix(limit - 1) + "…" : one
    }
}

/// Looks up packages in OSV.dev, a public list of known malware, before a command may fetch them.
enum Packages {
    static func wanted(_ command: String) -> [(kind: String, name: String)] {
        var out: [(String, String)] = []
        for part in command.components(separatedBy: CharacterSet(charactersIn: ";&|\n")) {
            let w = part.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            for (i, tool) in w.enumerated() {
                let next = i + 1 < w.count ? w[i + 1] : ""
                let kind: String, from: Int
                switch (tool, next) {
                case ("npm", "i"), ("npm", "install"), ("npm", "add"), ("pnpm", "add"), ("pnpm", "install"), ("yarn", "add"), ("bun", "add"): kind = "npm"; from = i + 2
                case ("npx", _), ("bunx", _): kind = "npm"; from = i + 1
                case ("pip", "install"), ("pip3", "install"): kind = "PyPI"; from = i + 2
                case ("uv", "add"): kind = "PyPI"; from = i + 2
                case ("cargo", "add"), ("cargo", "install"): kind = "crates.io"; from = i + 2
                default: continue
                }
                for p in w.dropFirst(from) where !p.hasPrefix("-") && !p.hasPrefix(".") && !p.contains("/") || p.hasPrefix("@") {
                    let body = p.hasPrefix("@") ? "@" + (p.dropFirst().split(separator: "@").first ?? "") : String(p.split(whereSeparator: { "@=<>~![".contains($0) }).first ?? "")
                    if !body.isEmpty { out.append((kind, body)) }
                    if tool == "npx" || tool == "bunx" { break }
                }
            }
        }
        return out
    }

    /// Names of the packages that are known malware, or nil when the list can't be reached.
    static func bad(_ list: [(kind: String, name: String)]) async -> [String]? {
        guard !list.isEmpty else { return [] }
        var r = URLRequest(url: URL(string: "https://api.osv.dev/v1/querybatch")!, timeoutInterval: 8)
        r.httpMethod = "POST"
        r.httpBody = JSON.object(["queries": .array(list.map { ["package": ["name": .string($0.name), "ecosystem": .string($0.kind)]] })]).line
        guard let (d, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200, let j = JSON.parse(d) else { return nil }
        return zip(list, j["results"].array).filter { $1["vulns"].array.contains { $0["id"].string?.hasPrefix("MAL-") == true } }.map(\.0.name)
    }
}
