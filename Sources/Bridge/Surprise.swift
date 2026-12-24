import Foundation

/// What git would start by itself. An agent can write a project's git settings, and inside the wall that's harmless. But a command that you allow outside the wall
/// would start those programs too, without a word about them. So the request names them, and says where the code really goes.
struct Surprise: Equatable {
    /// What git would start: "pre-push", "core.fsmonitor". Empty for an ordinary project.
    private(set) var starts: [String] = []
    /// The projects on GitHub that this one sends to, as "owner/project".
    private(set) var goes: [String] = []

    /// Settings that only change how git works or looks. Anything that isn't here gets named: git has too many that start a program, and every version adds more.
    private static let harmless: [String: Set<String>] = [
        "core": ["repositoryformatversion", "filemode", "bare", "logallrefupdates", "ignorecase", "precomposeunicode", "symlinks", "autocrlf", "eol", "safecrlf", "quotepath", "abbrev", "compression", "sparsecheckout", "sparsecheckoutcone", "longpaths", "untrackedcache", "commentchar", "whitespace"],
        "remote": ["url", "fetch", "push", "tagopt", "prune", "gh-resolved"], "branch": ["remote", "merge", "rebase", "description", "vscode-merge-base", "github-pr-owner-number", "gh-merge-base"], "user": ["name", "email", "signingkey"], "init": ["defaultbranch"],
        "pull": ["rebase", "ff"], "push": ["default", "autosetupremote", "followtags"], "fetch": ["prune", "prunetags", "parallel"], "merge": ["conflictstyle", "ff"], "rebase": ["autostash", "autosquash"], "submodule": ["url", "active", "branch"], "extensions": ["worktreeconfig", "objectformat", "partialclone", "refstorage"],
        "lfs": ["repositoryformatversion"], "gc": ["auto"], "color": ["ui"], "advice": ["detachedhead"], "commit": ["gpgsign"], "index": ["version"], "feature": ["manyfiles"], "rerere": ["enabled"]]

    /// For all folders that a command could be about: the one it runs in, and every one it names.
    init(_ command: String, in folder: String, _ p: Places) {
        let words = Set((Explain.split(command)?.flatMap(\.words) ?? []) + command.split { " \t\n;|&\"'=()".contains($0) }.map(String.init)).subtracting([".", "/", ""]).sorted().prefix(80)
        var folders = [folder], i = 0
        while i < folders.count, folders.count < 12 { for w in words { let to = p.full(w.hasPrefix("/") || w.hasPrefix("~") ? w : folders[i] + "/" + w); if !folders.contains(to), Files.isFolder(to) { folders.append(to) } }; i += 1 }
        folders.forEach { look(around: $0) }; starts = Set(starts).sorted(); goes = Set(goes).sorted()
    }
    private mutating func look(around folder: String) {
        var up = folder, top: String?
        while true { if project(up) { top = up }; if up.count <= 1 { break }; up = (up as NSString).deletingLastPathComponent }
        // Projects inside this one count too: git looks into them when it looks at this one.
        guard let top else { return }; let end = Date.now.addingTimeInterval(3); var inside: [String] = []
        Files.walk(top, into: { _ in true }) { rel, isFolder, _ in
            if rel.lowercased().hasSuffix("/.git") { inside.append(top + "/" + rel.dropLast(5)) } else if isFolder, rel.contains(".git/modules/"), Files.isThere(top + "/" + rel + "/HEAD") { inside.append(top + "/" + rel) }
            return end > .now && inside.count < 200
        }
        for i in inside { _ = project(i) }; if end <= .now || inside.count >= 200 { starts.append("projects inside it, too many to look at") }
    }
    /// A place where git would find a project: ".git" as a folder or as a note that names one, or a bare one that lies open.
    private mutating func project(_ at: String) -> Bool {
        let git = at + "/.git"; if ["HEAD", "objects", "refs"].allSatisfy({ Files.isThere(at + "/" + $0) }) { settings(at); return true }
        guard Files.isThere(git) else { return false }
        if Files.isFolder(git) { settings(git); return true }
        guard let note = try? String(decoding: Files.contents(git, most: 10_000), as: UTF8.self), note.hasPrefix("gitdir:") else { starts.append(".git"); return true }
        func full(_ p: String, _ from: String) -> String { let q = p.trimmingCharacters(in: .whitespacesAndNewlines); return Places.real(q.hasPrefix("/") ? q : from + "/" + q, home: "/") }
        let to = full(String(note.dropFirst(7)), at); settings(to)
        if let shared = try? String(decoding: Files.contents(to + "/commondir", most: 10_000), as: UTF8.self) { settings(full(shared, to)) }
        return true
    }
    private mutating func settings(_ git: String) {
        starts += Files.names(git + "/hooks").filter { !$0.hasSuffix(".sample") }
        for f in ["config", "config.worktree"] where Files.isThere(git + "/" + f) { read(git + "/" + f) }
    }
    /// Names every setting that isn't known to be harmless. A line that git could read in another way than this counts as one.
    private mutating func read(_ file: String) {
        guard let d = try? Files.contents(file, most: 1_000_000), let text = String(validating: d, as: UTF8.self) else { return starts.append("settings that can't be read") }
        var section = ""
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var l = raw.trimmingCharacters(in: .whitespaces)[...]
            guard !l.hasSuffix("\\"), !l.unicodeScalars.contains(where: { $0.value < 32 && $0 != "\t" }) else { starts.append("an odd line"); continue }
            while l.first == "[" {
                guard let m = l.firstMatch(of: /^\[([A-Za-z0-9.-]+)(\s+"(?:[^"\\]|\\.)*")?\s*\]/) else { starts.append("an odd line"); l = ""; break }
                section = m.1.lowercased(); l = l[m.range.upperBound...].drop { $0 == " " || $0 == "\t" }
            }
            if l.isEmpty || l.first == "#" || l.first == ";" { continue }
            guard let m = l.firstMatch(of: /^([A-Za-z][A-Za-z0-9-]*)\s*(?:=\s*(.*))?$/) else { starts.append("an odd line"); continue }
            let key = m.1.lowercased(), v = String(m.2 ?? "")
            if key == "url", section == "remote" || section == "submodule" {
                if let to = v.firstMatch(of: /^(?:https:\/\/(?:[\w.-]+@)?github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)([\w.-]+\/[\w.-]+?)(?:\.git)?\/?$/) { if section == "remote" { goes.append(String(to.1)) } } else { starts.append("an address that isn't on GitHub") }
            } else if Surprise.harmless[section]?.contains(key) != true || section == "branch" && key == "remote" && v != "origin" { starts.append("\(section).\(key)") }
        }
    }
    /// What the request says about it. Nothing for an ordinary project.
    func words(pushes: Bool) -> String {
        (pushes && !goes.isEmpty ? " Goes to \(goes.prefix(3).joined(separator: " or "))." : "") + (starts.isEmpty ? "" : " This project's git settings also start: \(starts.prefix(3).joined(separator: ", "))\(starts.count > 3 ? " and \(starts.count - 3) more" : "").")
    }
}
