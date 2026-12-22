import Foundation

/// Adds MacBridge to an AI app's own settings, so nobody has to edit a file by hand.
/// It only touches its own entry, and the old settings file is kept in the trash folder first.
public struct Connector: Sendable, Identifiable {
    enum Shape: Sendable { case json, toml }
    public let name: String
    let file: String, shape: Shape
    public var id: String { name }

    public static let all = [
        Connector(name: "Codex", file: ".codex/config.toml", shape: .toml),
        Connector(name: "Claude", file: "Library/Application Support/Claude/claude_desktop_config.json", shape: .json),
        Connector(name: "Claude Code", file: ".claude.json", shape: .json),
        Connector(name: "Antigravity", file: ".gemini/config/mcp_config.json", shape: .json),
    ]
    func path(_ home: String) -> String { home + "/" + file }
    public var isHere: Bool { FileManager.default.fileExists(atPath: (path(NSHomeDirectory()) as NSString).deletingLastPathComponent) }

    /// Who this app comes in as, if it's connected.
    public func agent(home: String = NSHomeDirectory()) -> String? {
        guard let t = try? String(contentsOfFile: path(home), encoding: .utf8) else { return nil }
        switch shape {
        case .json: return JSON.parse(Data(t.utf8))?["mcpServers"]["macbridge"]["args"].strings.last
        case .toml:
            let mine = t.split(separator: "\n").drop { $0.trimmingCharacters(in: .whitespaces) != "[mcp_servers.macbridge]" }.dropFirst().prefix { !$0.hasPrefix("[") }
            return mine.first { $0.hasPrefix("args") }.flatMap { l in l.firstIndex(of: "[").flatMap { JSON.parse(Data(l[$0...].utf8)) } }?.strings.last
        }
    }
    public func connect(_ agent: String, keep: Keep, program: String = Bundle.main.executablePath ?? "", home: String = NSHomeDirectory()) throws {
        let p = path(home), old = try? String(contentsOfFile: p, encoding: .utf8), new: String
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

    static func toml(_ old: String, _ agent: String, _ program: String) throws -> String {
        func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        // Drop our old entry: from its heading to the next one.
        var out: [Substring] = [], ours = false
        for l in old.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { ours = t.hasPrefix("[mcp_servers.macbridge]") || t.hasPrefix("[mcp_servers.macbridge.") }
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
