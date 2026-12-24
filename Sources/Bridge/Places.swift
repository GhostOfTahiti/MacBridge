import Foundation

/// What the owner chose. Nothing personal is written into the code: this comes from gate.json.
public struct Settings: Codable, Sendable, Equatable {
    public struct Guarded: Codable, Sendable, Equatable {
        public var path: String, label: String
        public init(path: String, label: String) { self.path = path; self.label = label }
    }
    public var owner: String
    /// Folders where agents work without asking. "{agent}" stands for the agent's own name.
    public var work: [String]
    /// Folders inside or outside the work folders where every change is asked for.
    public var guarded: [Guarded]
    /// Extra files or folders that hold secrets.
    public var secret: [String]
    /// MacBridge's own code and builds. Only its developers get in.
    public var own: [String]?
    public var trash: String
    /// Where agents in the cloud knock, such as macbridge.example.com.
    public var address: String?
    /// Switched off by the owner for every agent, whatever macOS allows.
    public var noSeeing: Bool?, noPressing: Bool?

    public init(owner: String, work: [String], guarded: [Guarded] = [], secret: [String] = [], trash: String) {
        self.owner = owner; self.work = work; self.guarded = guarded; self.secret = secret; self.trash = trash
    }
    public static let fresh = Settings(
        owner: NSFullUserName().split(separator: " ").first.map(String.init) ?? "the owner",
        work: ["~/MacBridge/{agent}", "~/MacBridge/Projects"], trash: "~/MacBridge/Trash")
}

public enum Access: Equatable, Sendable {
    case free
    case ask(String)    // finishes the sentence "<agent> wants to …"
    case never(String)
}

/// Decides where one agent may read and write.
public struct Places: Sendable {
    public let home: String, support: String, trash: String
    public let work: [String]
    let guarded: [Settings.Guarded], secret: [String]
    /// MacBridge's own folders that are closed for this agent. Empty for a developer.
    let closed: [String]

    /// Parts of ~/Library that hold tools and caches. Everything else there is private.
    static let openLibrary = ["Developer", "Fonts", "Caches", "Python", "Mobile Documents/com~apple~CloudDocs"]
    static let secretHome = [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".config/gh", ".config/gcloud", ".netrc", ".npmrc",
        ".pypirc", ".git-credentials", ".cargo/credentials.toml", ".codex/auth.json", ".claude/.credentials.json", ".claude.json",
        ".gemini/oauth_creds.json", ".zsh_history", ".bash_history"]
    /// Files that hold keys wherever they are. The same pattern goes into the wall.
    static let secretName = #"/(id_(rsa|dsa|ecdsa|ed25519)|key\.pem|keychain\.pass|\.env|\.env\.(local|production|development|prod|dev)|[^/]*\.(p12|pfx|p8|keychain|keychain-db)|[^/]*private[^/]*\.pem)$"#

    public init(_ s: Settings, agent: String, home: String = NSHomeDirectory(), support: String? = nil, developer: Bool = false) {
        self.home = home
        self.support = support ?? home + "/Library/Application Support/MacBridge"
        func full(_ p: String) -> String {
            Places.real(p.replacingOccurrences(of: "{agent}", with: agent), home: home)
        }
        trash = full(s.trash)
        work = s.work.map(full)
        guarded = s.guarded.map { .init(path: full($0.path), label: $0.label) }
        secret = s.secret.map(full)
        closed = developer ? [] : (s.own ?? []).map(full)
    }
    static let onlyDevelopers = "That's MacBridge itself. Only its developers can go there. If that's your role, call `workshop` first."

    public func full(_ path: String) -> String { Places.real(path, home: home) }

    /// The one true path: "~" and ".." worked out, and every link followed, even when the last parts don't exist yet.
    static func real(_ path: String, home: String) -> String {
        var p = path
        if p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() }
        if !p.hasPrefix("/") { p = home + "/" + p }
        var at = "/"
        for part in p.split(separator: "/", omittingEmptySubsequences: true) where part != "." {
            if part == ".." { at = (at as NSString).deletingLastPathComponent; continue }
            let next = (at as NSString).appendingPathComponent(String(part))
            if let r = realpath(next, nil) { at = String(cString: r); free(r) }
            else if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: next) {
                at = real(link.hasPrefix("/") ? link : at + "/" + link, home: home)   // a link to something that isn't there yet
            } else { at = next }
        }
        let data = "/System/Volumes/Data"
        return at.hasPrefix(data + "/") ? String(at.dropFirst(data.count)) : at
    }

    /// Mac file names ignore capitals and accent forms, so comparisons do too.
    static func fold(_ p: String) -> String { p.precomposedStringWithCanonicalMapping.lowercased() }
    static func inside(_ p: String, _ root: String) -> Bool {
        let a = fold(p), b = fold(root)
        return a == b || a.hasPrefix(b.hasSuffix("/") ? b : b + "/")
    }

    var secretFolders: [String] { Places.secretHome.map { home + "/" + $0 } + secret }
    func isSecret(_ p: String) -> Bool {
        if secretFolders.contains(where: { Places.inside(p, $0) }) { return true }
        let library = home + "/Library"
        if Places.inside(p, library), Places.fold(p) != Places.fold(library),
           !Places.openLibrary.contains(where: { Places.inside(p, library + "/" + $0) }) { return true }
        return Places.fold(p).range(of: Places.secretName, options: .regularExpression) != nil
    }

    /// `path` must come from `full`.
    public func read(_ path: String) -> Access {
        if Places.inside(path, support) || path.hasPrefix("/dev/") || path.hasPrefix("/.vol") { return .never("That's MacBridge's own data. No agent can open it.") }
        if closed.contains(where: { Places.inside(path, $0) }) { return .never(Places.onlyDevelopers) }
        return isSecret(path) ? .ask("open a private file") : .free
    }

    public func write(_ path: String) -> Access { rule(path) ?? .ask("change something in \(place(path))") }
    /// Nil for ordinary places outside the work folders.
    private func rule(_ path: String) -> Access? {
        if Places.inside(path, support) || path.hasPrefix("/dev/") || path.hasPrefix("/.vol") { return .never("That's MacBridge's own data. No agent can change it.") }
        if closed.contains(where: { Places.inside(path, $0) }) { return .never(Places.onlyDevelopers) }
        if Places.inside(path, "/System") || work.contains(where: { Places.fold($0) == Places.fold(path) }) || Places.fold(path) == Places.fold(home) {
            return .never("That folder itself can't be changed.")
        }
        if ([support, trash] + secretFolders + closed).contains(where: { Places.inside($0, path) }) { return .never("That folder holds things agents can't move.") }
        if isSecret(path) { return .ask("change a private file") }
        if let g = guarded.first(where: { Places.inside(path, $0.path) || Places.inside($0.path, path) }) { return .ask("change \(g.label)") }
        if Places.inside(path, trash) { return .ask("change something in the trash") }
        if work.contains(where: { Places.inside(path, $0) }) || Places.inside(path, "/private/tmp") { return .free }
        return nil
    }

    /// The project or top folder that a path belongs to: what a command may change, and what gets a safety copy.
    public func root(of path: String) -> String? {
        guard case .free? = rule(path + "/x"), let w = work.filter({ Places.inside(path, $0) }).max(by: { $0.count < $1.count }) else { return nil }
        let rest = path.dropFirst(w.count).split(separator: "/")
        return rest.isEmpty ? w : w + "/" + rest[0]
    }

    /// A short name people recognise, such as "Website" or "Pictures".
    public func place(_ path: String) -> String {
        if let r = root(of: path) { return (r as NSString).lastPathComponent }
        if Places.inside(path, home) {
            return path.dropFirst(home.count).split(separator: "/").first.map(String.init) ?? "your home folder"
        }
        return path.split(separator: "/").first.map(String.init) ?? "the disk"
    }
    public func short(_ path: String) -> String { Places.inside(path, home) ? "~" + path.dropFirst(home.count) : path }
}
