import Foundation

/// Adds MacBridge to an AI app's own settings, so nobody has to edit a file by hand.
/// It only touches its own entry, and the old settings file is kept in the trash first.
public struct Connector: Sendable, Identifiable {
    enum Shape: Sendable { case json, toml }
    public let name: String
    let file: String, shape: Shape
    /// Where its version for the Terminal keeps its settings. That one is used when the app itself isn't here.
    var other: String? = nil
    public var id: String { name }

    public static let all = [
        Connector(name: "Codex", file: ".codex/config.toml", shape: .toml),
        Connector(name: "Claude", file: "Library/Application Support/Claude/claude_desktop_config.json", shape: .json, other: ".claude.json"),
        Connector(name: "Antigravity", file: ".gemini/config/mcp_config.json", shape: .json),
    ]
    /// The settings files to use. The Claude app reads its own file for chats and for code, so the other one only counts without the app, or when MacBridge is in there already.
    func paths(_ home: String) -> [String] {
        let app = home + "/" + file, second = other.map { home + "/" + $0 }, f = FileManager.default
        guard f.fileExists(atPath: (app as NSString).deletingLastPathComponent) else { return [second ?? app] }
        return [app] + (second.flatMap { agent(in: $0) != nil ? [$0] : nil } ?? [])
    }
    public var isHere: Bool { isHere(NSHomeDirectory()) }
    func isHere(_ h: String) -> Bool { let f = FileManager.default; return f.fileExists(atPath: (h + "/" + file as NSString).deletingLastPathComponent) || other.map { f.fileExists(atPath: h + "/" + $0) } == true }

    /// Who this app comes in as, if it's connected.
    public func agent(home: String = NSHomeDirectory()) -> String? { paths(home).lazy.compactMap(agent(in:)).first }
    private func agent(in file: String) -> String? {
        guard let t = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        switch shape {
        case .json: return JSON.parse(Data(t.utf8))?["mcpServers"]["macbridge"]["args"].strings.last
        case .toml: return Connector.value("args", in: t, under: Connector.mine)?.strings.last
        }
    }
    /// One setting from a .toml file: under a heading, or above all of them.
    static func value(_ key: String, in text: String, under: String? = nil) -> JSON? {
        let lines = text.split(separator: "\n").map(String.init), part = under == nil ? lines[...] : lines.drop { heading($0) != under }.dropFirst()
        for l in part.prefix(while: { heading($0) == nil }) {
            guard let m = l.firstMatch(of: /^\s*([\w-]+)\s*=\s*(\[[^\]]*\]|"[^"]*"|'[^']*'|[\w.]+)/), m.1 == key else { continue }
            return JSON.parse(Data((m.2.first == "'" ? "\"" + m.2.dropFirst().dropLast() + "\"" : String(m.2)).utf8))
        }
        return nil
    }
    public func connect(_ agent: String, keep: Keep, program: String = Bundle.main.executablePath ?? "", home: String = NSHomeDirectory()) throws {
        for p in paths(home) { try connect(agent, p, keep, program) }
    }
    private func connect(_ agent: String, _ p: String, _ keep: Keep, _ program: String) throws {
        let old = try? String(contentsOfFile: p, encoding: .utf8), new: String
        switch shape {
        case .toml: new = try Connector.toml(old ?? "", agent, program)
        case .json: new = try Connector.json(old ?? "", agent, program)
        }
        if old != nil { try keep.copy(p, topic: "\(name) settings") }
        let mode = (try? FileManager.default.attributesOfItem(atPath: p)[.posixPermissions]) ?? 0o600
        try Keep.makeFolder(for: p)
        try Data(new.utf8).write(to: URL(fileURLWithPath: p), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: p)
    }

    private static let mine = "mcp_servers.macbridge"
    /// What a "[heading]" says, however it's spelled. Nil for any other line, also for the "[" of a list.
    private static func heading(_ l: String) -> String? {
        guard let m = l.firstMatch(of: /^\s*\[\[?\s*([^\[\]"',=]+|(?:[\w.\- ]|"[^"]*"|'[^']*')+?)\s*\]\]?\s*(#.*)?$/) else { return nil }
        return String(m.1.replacing(/\s*\.\s*/, with: ".").replacing(/["']/, with: "").trimmingCharacters(in: .whitespaces))
    }
    static func toml(_ old: String, _ agent: String, _ program: String) throws -> String {
        func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        // Drop our old entry: from its heading to the next one.
        var out: [Substring] = [], ours = false
        for l in old.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if let h = heading(t) { ours = h == mine || h.hasPrefix(mine + ".") }
            if !ours { out.append(l) }
        }
        let rest = out.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return (rest.isEmpty ? "" : rest + "\n\n") + "[mcp_servers.macbridge]\ncommand = \(quote(program))\nargs = [\"connect\", \(quote(agent))]\nstartup_timeout_sec = 20\ntool_timeout_sec = 120\n"
    }
    static func json(_ old: String, _ agent: String, _ program: String) throws -> String {
        var all: [String: Any] = [:]
        if !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any] else { throw Refusal("That app's settings file can't be read, so it was left alone.") }
            all = o
        }
        var servers = all["mcpServers"] as? [String: Any] ?? [:]
        servers["macbridge"] = ["command": program, "args": ["connect", agent]]
        all["mcpServers"] = servers
        return String(decoding: try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) + "\n"
    }
}

/// What an AI app on this Mac can do without MacBridge. It comes from that app's own settings, which are only read here.
public struct Aside: Sendable, Equatable, Identifiable {
    public let name: String, can: String
    /// How the owner closes that way. Nil when it's closed.
    public let how: String?
    public var id: String { name }

    public static func all(_ home: String = NSHomeDirectory()) -> [Aside] {
        func text(_ p: String) -> String { (try? String(contentsOfFile: home + "/" + p, encoding: .utf8)) ?? "" }
        return Connector.all.filter { $0.isHere(home) }.map { c in
            switch c.name {
            case "Codex":
                let t = text(".codex/config.toml"), mode = Connector.value("sandbox_mode", in: t)?.string, more = Connector.value("writable_roots", in: t, under: "sandbox_workspace_write")?.strings.count ?? 0
                if mode == "read-only", Connector.value("approvals_reviewer", in: t)?.string != "auto_review" { return Aside(name: c.name, can: "Asks you before it changes anything", how: nil) }
                return Aside(name: c.name, can: mode == "danger-full-access" ? "Can change everything by itself" : "Can change its project\(more == 0 ? "" : " and \(more) more folder\(more == 1 ? "" : "s")") by itself",
                             how: "In ~/.codex/config.toml, set sandbox_mode to \"read-only\" and approvals_reviewer to \"user\". Then pick Custom under Codex's message box.")
            case "Claude":
                let no = JSON.parse(Data(text(".claude/settings.json").utf8))?["permissions"]["deny"].strings ?? []
                if no.contains("*") || Set(tools).isSubset(of: no) { return Aside(name: c.name, can: "Only works in folders you add to a chat", how: nil) }
                return Aside(name: c.name, can: "Its Code tab, and folders you add to a chat", how: "In ~/.claude/settings.json, put \(tools.joined(separator: ", ")) in the deny list under permissions. In chats, don't add folders.")
            default:
                let s = JSON.parse(Data(text(".gemini/config/config.json").utf8))?["userSettings"], no = s?["globalPermissionGrants"]["deny"].strings ?? []
                if no.contains("command(*)"), no.contains("write_file(*)") { return Aside(name: c.name, can: "Can only read by itself", how: nil) }
                return Aside(name: c.name, can: s?["permissionPreset"].string?.hasSuffix("TURBO") == true ? "Can change everything by itself" : "Can change its project by itself",
                             how: "In Antigravity, open Settings, then Permissions, and add command(*) and write_file(*) to Deny.")
            }
        }
    }
    private static let tools = ["Bash", "Edit", "Write", "NotebookEdit"]
}
