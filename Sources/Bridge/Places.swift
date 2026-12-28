import Foundation

/// What the owner chose. Nothing personal is written into the code: this comes from gate.json.
public struct Settings: Codable, Sendable, Equatable {
    public struct Guarded: Codable, Sendable, Equatable {
        public var path: String, label: String
        public init(path: String, label: String) { self.path = path; self.label = label }
    }
    public var assignments: [Assignment]?
    var folders: [String: Folder]?
    public var owner: String
    /// Folders where agents work without asking. "{agent}" stands for the agent's own name, and "{app}" for every folder that's there already, such as one for each AI app.
    public var work: [String]
    /// Folders inside or outside the work folders where every change is asked for.
    public var guarded: [Guarded]
    /// Extra files or folders that hold secrets.
    public var secret: [String]
    /// MacBridge's own code and builds. Only its developers get in.
    public var own: [String]?
    public var trash: String
    /// The folder that `trash` was before the Mac's own Trash. Going back to an older version needs it.
    public var oldTrash: String?
    /// Agents that share an app but stay apart, because the owner said so. As "Ada|Juno".
    public var apart: [String]?
    /// The version that last set this up, so an update can bring old settings along once.
    public var made: String?
    /// Where agents in the cloud knock, such as macbridge.example.com.
    public var address: String?
    /// Switched off by the owner for every agent, whatever macOS allows.
    public var noSeeing: Bool?, noPressing: Bool?

    public init(owner: String, work: [String], guarded: [Guarded] = [], secret: [String] = [], trash: String) {
        self.owner = owner; self.work = work; self.guarded = guarded; self.secret = secret; self.trash = trash; made = "1.1.0"
    }
    public static let fresh = Settings(owner: NSFullUserName().split(separator: " ").first.map(String.init) ?? "the owner", work: ["~/MacBridge/{agent}", "~/MacBridge/Projects"], trash: Settings.macTrash)
    public static let macTrash = "~/.Trash"
    public var usesMacTrash: Bool { trash == Settings.macTrash }
}

public enum Access: Equatable, Sendable {
    case free
    case ask(String)    // finishes the sentence "<agent> wants to …"
    case never(String)
}

/// Decides where one agent may read and write.
public struct Places: Sendable {
    public let home: String, support: String, trash: String, work: [String]
    let guarded: [Settings.Guarded], secretFolders: [String]
    private let userSecrets: Set<[UInt8]>
    /// The work folders as an agent reads them. With a folder for each app, that's its own one, or how to find it when it has none yet.
    public var told: [String] {
        said.flatMap { w in
            let mine = Places.each(w, agent, home, opens: true), here = mine.filter(Files.isFolder), name = w.replacingOccurrences(of: "{agent}", with: agent)
            return (!w.contains("{app}") ? mine : here.isEmpty ? [name.replacingOccurrences(of: "{app}", with: "[your app]")] : here).map(short)
        }
    }
    private let said: [String], agent: String
    /// MacBridge's own folders that are closed for this agent. Empty for a developer.
    let closed: [String]
    let readOnly: [String], hidden: [String], assigned: [String]
    public var hasExclusions: Bool { !readOnly.isEmpty || !hidden.isEmpty }
    private let noWrite: [[UInt8]], noRead: [[UInt8]]
    /// The same places the way the disk compares names. Working them out takes time, so it's done once.
    private let k: (home: [UInt8], support: [UInt8], library: [UInt8], work: [[UInt8]], guarded: [[UInt8]], secret: [[UInt8]], closed: [[UInt8]], trash: [UInt8], open: [[UInt8]])

    /// Parts of ~/Library that hold tools and caches. Everything else there is private.
    static let openLibrary = ["Developer", "Fonts", "Caches", "Python", "Mobile Documents/com~apple~CloudDocs"]
    static let secretHome = [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".config/gh", ".config/gcloud", ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".cargo/credentials.toml", ".codex/auth.json",
        ".claude/.credentials.json", ".claude.json", ".gemini/oauth_creds.json", ".zsh_history", ".bash_history", ".Trash"]
    /// Files that hold keys wherever they are: by their whole name, or by how it ends.
    static let secretNames = ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "key.pem", "keychain.pass", ".env", ".env.local", ".env.production", ".env.development", ".env.prod", ".env.dev"], secretEnds = [".p12", ".pfx", ".p8", ".keychain", ".keychain-db"]
    static func isSecretName(_ n: String) -> Bool { secretNames.contains(n) || secretEnds.contains(where: n.hasSuffix) || n.hasSuffix(".pem") && n.contains("private") }
    /// The same rule for the wall, which compares capitals, so every letter is there twice.
    static let secretPattern: String = {
        func any(_ s: String) -> String { s.map { $0.isLetter ? "[\($0)\($0.uppercased())]" : $0 == "." ? "\\." : "\($0)" }.joined() }
        return "/(" + secretNames.map(any).joined(separator: "|") + "|[^/]*(" + secretEnds.map(any).joined(separator: "|") + ")|[^/]*" + any("private") + "[^/]*" + any(".pem") + ")$"
    }()

    public init(_ s: Settings, agent: String, home: String = NSHomeDirectory(), support: String? = nil, developer: Bool = false, stableID: UUID? = nil) {
        self.home = home; self.support = Places.real(support ?? home + "/Library/Application Support/MacBridge", home: home)
        func full(_ p: String) -> String { Places.real(p, home: home) }
        var blocked: [String] = [], locked: [String] = [], mine: [String] = [], changed = Set<String>()
        for (line, folder) in s.folders ?? [:] {
            let path = Settings.fixed(line, home: home)
            guard full(path) != path || Settings.Folder.Identity(path) != folder.identity else { continue }
            changed.insert(line)
            // A replacement never inherits a grant. A moved restriction stays shut pending approval.
            blocked.append(path)
            if let moved = folder.moved() { blocked.append(moved) }
            else if !s.work.contains(line) || (s.assignments ?? []).contains(where: { $0.path == line }) ||
                        s.secret.contains(line) || s.guarded.contains(where: { $0.path == line }) || s.own?.contains(line) == true {
                blocked.append("/")
            }
        }
        for rule in s.assignments ?? [] {
            let path = Settings.fixed(rule.path, home: home)
            guard path.hasPrefix("/"), path == full(rule.path), !changed.contains(rule.path),
                  s.folders?[rule.path] != nil else { blocked.append(changed.contains(rule.path) ? path : "/"); continue }
            if stableID == rule.agent { mine.append(rule.path) }
            else if rule.mode == .private { blocked.append(path) }
            else { locked.append(path) }
        }
        assigned = mine.map(full)
        hidden = blocked; readOnly = locked; noRead = blocked.map(Places.fold); noWrite = locked.map(Places.fold)
        let available = (s.work + mine).filter { line in
            let path = Settings.fixed(line, home: home)
            return !changed.contains(line) && !blocked.contains { Places.inside(path, $0) } && !locked.contains { Places.inside(path, $0) }
        }
        said = available; self.agent = agent; trash = full(s.trash)
        work = available.flatMap { Places.each($0, agent, home, opens: true) }
        guarded = s.guarded.flatMap { g in Places.each(g.path, agent, home, opens: false).map { .init(path: $0, label: g.label) } }
        // Some people keep the real .ssh somewhere else and link to it, so both places count.
        let builtIn = Places.secretHome.flatMap { n -> [String] in let a = home + "/" + n; guard Places.hasLink(n, in: home) else { return [a] }; let b = Places.real(a, home: home); return a == b ? [a] : [a, b] }
        let extra = s.secret.map(full)
        userSecrets = Set(extra.map(Places.fold)).subtracting(builtIn.map(Places.fold))
        secretFolders = builtIn + extra; closed = developer ? [] : (s.own ?? []).map(full)
        let f = Places.fold, library = home + "/Library"
        k = (f(home), f(self.support), f(library), work.map(f), guarded.map { f($0.path) }, secretFolders.map(f), closed.map(f), f(trash), Places.openLibrary.map { f(library + "/" + $0) })
    }

    public func full(_ path: String) -> String { Places.real(path, home: home) }

    /// A line from the owner's lists as real paths: one, or one for every folder that "{app}" stands for. A work folder there can't be a shortcut: an agent could leave one in its own folder that opens another place for somebody else.
    private static func each(_ line: String, _ agent: String, _ home: String, opens: Bool) -> [String] {
        let line = line.replacingOccurrences(of: "{agent}", with: agent)
        guard let app = line.range(of: "/{app}") else {
            let path = real(line, home: home)
            return opens && fold(path) != fold(Settings.fixed(line, home: home)) ? [] : [path]
        }
        let fixed = String(line[..<app.lowerBound]), top = real(fixed, home: home)
        if opens && fold(top) != fold(Settings.fixed(fixed, home: home)) { return [] }
        return Files.names(top).sorted().compactMap { n in
            var s = stat(); guard lstat(top + "/" + n, &s) == 0, s.st_mode & S_IFMT == S_IFDIR else { return nil }
            let said = top + "/" + n + line[app.upperBound...], at = real(said, home: home)
            return opens && fold(at) != fold(said) ? nil : at
        }
    }
    /// A folder line as somebody types it: "~/AI/[app]/[their name]". Nil when there's no such folder.
    public static func line(_ typed: String, home: String = NSHomeDirectory(), allowFile: Bool = false) -> String? {
        var p = words(typed.trimmingCharacters(in: .whitespaces)); while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        guard p.hasPrefix("~/") || p.hasPrefix("/"), p.count > 2 else { return nil }
        let path = p.hasPrefix("~/") ? home + p.dropFirst() : p
        var info = stat()
        if allowFile, !p.contains("{"), !p.contains("/["), lstat(path, &info) == 0,
           info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, real(path, home: home) == path { return p }
        let base = path.components(separatedBy: "/[app]")[0].components(separatedBy: "/[their name]")[0]
        guard Files.isFolder(base) else { return nil }
        return p.replacingOccurrences(of: "[their name]", with: "{agent}").replacingOccurrences(of: "[app]", with: "{app}")
    }
    /// The same line as the owner reads it.
    public static func words(_ line: String) -> String { line.replacingOccurrences(of: "{agent}", with: "[their name]").replacingOccurrences(of: "{app}", with: "[app]") }
    /// What became of a folder in the owner's lists. A rule for a folder that was moved or renamed guards nothing any more, without anybody noticing.
    public enum Spot: Equatable, Sendable { case there, gone, shortcut(String) }
    public static func spot(_ path: String, home: String = NSHomeDirectory()) -> Spot {
        let fixed = path.components(separatedBy: "/{")[0], at = real(fixed, home: home), house = real(home, home: home)
        guard FileManager.default.fileExists(atPath: at) else { return .gone }
        let below = fixed.hasPrefix("~") ? fixed.dropFirst() : fixed.hasPrefix(home + "/") ? fixed.dropFirst(home.count) : ""
        return hasLink(String(below), in: home) ? .shortcut((at.hasPrefix(house + "/") ? "~" + at.dropFirst(house.count) : at) + path.dropFirst(fixed.count)) : .there
    }

    /// The one true path: "~" and ".." worked out, and every link followed, even when the last parts don't exist yet. Links that go in a circle lead nowhere, so after 32 links the rest stays as it is.
    /// macOS opens nothing with a name over 1,024 letters, so a very long one becomes a place where nobody gets in.
    static func real(_ path: String, home: String) -> String { var links = 32; return path.utf8.count > 4096 ? "/.too long" : follow(path, home, &links) }
    private static func follow(_ path: String, _ home: String, _ links: inout Int) -> String {
        var p = path, at = "/", gone = false      // `gone`: nothing is there any more, so there's nothing to look at below it either
        if p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() } else if !p.hasPrefix("/") { p = home + "/" + p }
        if let r = realpath(p, nil) { at = String(cString: r); free(r) } else {
            for part in p.split(separator: "/") where part != "." {
                if part == ".." { at = (at as NSString).deletingLastPathComponent; gone = false; continue }
                let next = at == "/" ? "/" + part : at + "/" + part
                if gone { at = next }
                else if let r = realpath(next, nil) { at = String(cString: r); free(r) }
                else if links > 0, let link = try? FileManager.default.destinationOfSymbolicLink(atPath: next) { links -= 1; at = follow(link.hasPrefix("/") ? link : at + "/" + link, home, &links) }      // a link to something that isn't there yet
                else { at = next; gone = true }
            }
        }
        let data = "/System/Volumes/Data"
        return at.hasPrefix(data + "/") ? String(at.dropFirst(data.count)) : at
    }

    /// Whether any part of `rel` is a link, or `root` is written another way than it really is. Most aren't, and looking is much quicker than following.
    private static func hasLink(_ rel: String, in root: String) -> Bool {
        var at = root, s = stat()
        for part in rel.split(separator: "/") { at += "/" + part; guard lstat(at, &s) == 0 else { return false }; if s.st_mode & S_IFMT == S_IFLNK { return true } }
        return false
    }

    /// Mac file names ignore capitals and accent forms, so comparisons do too.
    static func fold(_ p: String) -> [UInt8] {
        var p = p
        if let plain = p.withUTF8({ b in b.allSatisfy { $0 < 128 } ? b.map { $0 >= 65 && $0 <= 90 ? $0 | 32 : $0 } : nil }) { return plain }
        return Array(p.decomposedStringWithCanonicalMapping.uppercased().folding(options: .caseInsensitive, locale: nil).decomposedStringWithCanonicalMapping.utf8)      // by way of capitals, because some letters only meet there
    }
    private static let system = fold("/System"), tmp = fold("/private/tmp")
    /// Both have to be folded.
    static func inside(_ a: [UInt8], _ b: [UInt8]) -> Bool { a.count >= b.count && memcmp(a, b, b.count) == 0 && (a.count == b.count || b.last == 47 || a[b.count] == 47) }
    static func inside(_ p: String, _ root: String) -> Bool { inside(fold(p), fold(root)) }

    private func isSecret(_ p: [UInt8]) -> Bool {
        if k.secret.contains(where: { Places.inside(p, $0) }) || p.count > k.library.count && Places.inside(p, k.library) && !k.open.contains(where: { Places.inside(p, $0) }) { return true }
        return Places.isSecretName(String(decoding: p[(p.lastIndex(of: 47).map { $0 + 1 } ?? 0)...], as: UTF8.self))
    }
    /// What nobody gets to, not even by asking.
    private func shut(_ p: [UInt8], _ verb: String) -> Access? {
        if noRead.contains(where: { Places.inside(p, $0) }) { return .never("That folder is private.") }
        if Places.inside(p, k.support) { return .never("That's MacBridge's own data. No agent can \(verb) it.") }
        // Devices, and macOS's hidden second names for every file, such as /.nofollow/Users and /.vol.
        if p.starts(with: "/dev/".utf8) || p.starts(with: "/.".utf8) { return .never("That isn't an ordinary file. Use its own path.") }
        return k.closed.contains { Places.inside(p, $0) } ? .never("That's MacBridge itself. Only its developers can go there. If you're one of them, call `workshop` first.") : nil
    }
    /// `path` must come from `full`.
    public func read(_ path: String) -> Access { let p = Places.fold(path); return shut(p, "open") ?? (isSecret(p) ? .ask("open a private file") : .free) }
    public func write(_ path: String) -> Access {
        let p = Places.fold(path)
        var s = stat()
        let file = userSecrets.contains(p) && lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG && s.st_nlink == 1
        return rule(p, privateFile: file) ?? .ask("change something in \(place(path))")
    }
    /// Nil for ordinary places outside the work folders.
    private func rule(_ p: [UInt8], privateFile: Bool = false) -> Access? {
        if let no = shut(p, "change") { return no }
        if noWrite.contains(where: { Places.inside(p, $0) || Places.inside($0, p) }) || noRead.contains(where: { Places.inside($0, p) }) {
            return .never("That folder or something inside it is reserved.")
        }
        if assigned.contains(where: { Places.inside(Places.fold($0), p) }) { return .never("That folder holds a reserved folder.") }
        if Places.inside(p, Places.system) || k.work.contains(p) || p == k.home { return .never("That folder itself can't be changed.") }
        if ([k.support, k.trash] + k.closed).contains(where: { Places.inside($0, p) }) || k.secret.contains(where: { (!privateFile || $0 != p) && Places.inside($0, p) }) { return .never("That folder holds things agents can't move.") }
        if isSecret(p) { return .ask("change a private file") }
        if let g = k.guarded.firstIndex(where: { Places.inside(p, $0) || Places.inside($0, p) }) { return .ask("change \(guarded[g].label)") }
        if Places.inside(p, k.trash) { return .ask("change something in the trash") }
        return k.work.contains { Places.inside(p, $0) } || Places.inside(p, Places.tmp) ? .free : nil
    }

    /// The project or top folder that a path belongs to: what a command may change, and what gets a safety copy.
    public func root(of path: String) -> String? {
        let p = Places.fold(path)
        guard case .free? = rule(p + Array("/x".utf8)), let w = work.indices.filter({ Places.inside(p, k.work[$0]) }).max(by: { work[$0].count < work[$1].count }) else { return nil }
        let root = path.dropFirst(work[w].count).split(separator: "/").first.map { work[w] + "/" + $0 } ?? work[w]
        return hidden.contains { Places.inside($0, root) } ? nil : root
    }
    /// A short name people recognise, such as "Website" or "Pictures".
    public func place(_ path: String) -> String {
        if let r = root(of: path) { return (r as NSString).lastPathComponent }
        let mine = Places.inside(path, home), first = path.dropFirst(mine ? home.count : 0).split(separator: "/").first.map(String.init)
        return first ?? (mine ? "your home folder" : "the disk")
    }
    public func short(_ path: String) -> String { Places.inside(path, home) ? "~" + path.dropFirst(home.count) : path }
}
