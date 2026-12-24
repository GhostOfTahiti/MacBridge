import Foundation

/// Nothing an agent removes or replaces is lost: the old version goes to the Trash first, or to a folder the owner picked.
public struct Keep: Sendable {
    public let trash: String, agent: String
    /// MacBridge's own folder. It remembers there what it put away, so it can clear it after 30 days.
    let support: String?
    /// Moves one thing into the Mac's own Trash and says where it is now. Tests use a pretend one.
    var bin: @Sendable (String) throws -> String = { path in
        var to: NSURL?; try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &to); return to?.path ?? path
    }
    public init(trash: String, agent: String, support: String? = nil) { self.trash = trash; self.agent = agent; self.support = support }
    init(_ p: Places, agent: String) { self.init(trash: p.trash, agent: agent, support: p.support) }
    /// True when old versions go to the Mac's own Trash. They're gathered in a folder first, so the Trash gets that one folder and not a file for every change.
    var isMacs: Bool { support != nil && trash.hasSuffix("/.Trash") }

    static let day = "%Y-%m-%d", europe = "%d-%m-%Y"
    static func stamp(_ format: String, _ date: Date = .now) -> String {
        var t = time_t(date.timeIntervalSince1970.rounded(.down)), l = tm(); localtime_r(&t, &l)
        return String(unsafeUninitializedCapacity: 40) { b in b.withMemoryRebound(to: CChar.self) { strftime($0.baseAddress!, 40, format, &l) } }
    }
    /// trash/Ada/22-12-2026/14-05 Website, or for the Mac's own Trash a folder called "Ada, Website, 22-12-2026".
    func shelf(_ topic: String) -> String {
        let topic = topic.isEmpty ? "Files" : topic, day = Keep.stamp(Keep.europe), time = Keep.stamp("%H-%M")
        return if isMacs, let support { "\(support)/Leaving/\(agent), \(topic), \(day)/\(time)" } else { "\(trash)/\(agent)/\(day)/\(time) \(topic)" }
    }
    static func free(_ path: String) -> String {
        let u = path as NSString, end = u.pathExtension.isEmpty ? "" : "." + u.pathExtension, base = u.deletingPathExtension; var p = path, n = 1
        while Files.isThere(p) { n += 1; p = "\(base) \(n)\(end)" }
        return p
    }
    static func makeFolder(for file: String) throws { try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }

    /// Moves a file or folder into the trash and says where it went.
    @discardableResult func remove(_ path: String, topic: String) throws -> String {
        if isMacs { let to = try bin(path); note(to); return to }
        let shelf = shelf(topic), to = Keep.free(shelf + "/" + (path as NSString).lastPathComponent)
        try Keep.makeFolder(for: to); try Files.move(path, to); note(shelf); return to
    }
    /// Keeps a copy of a file that's about to be replaced. On an Apple disk this takes no time and no space.
    @discardableResult func copy(_ path: String, topic: String) throws -> String {
        let shelf = shelf(topic), to = Keep.free(shelf + "/" + (path as NSString).lastPathComponent)
        try Keep.makeFolder(for: to); try Keep.clone(path, to); kept(shelf); return to
    }
    static func clone(_ from: String, _ to: String) throws { if clonefile(from, to, UInt32(CLONE_NOFOLLOW)) != 0 { try FileManager.default.copyItem(atPath: from, toPath: to) } }
    /// Where something is kept, for the agent to pass on.
    func place(_ kept: String, _ p: Places) -> String {
        guard let support, kept.hasPrefix(support + "/Leaving/") else { return p.short(kept) }
        return "the Trash, folder \"\(kept.dropFirst(support.count + 9).split(separator: "/").first ?? "")\""
    }

    /// Moves the gathered folders to the Trash once nothing was added for `quiet` seconds.
    func leave(quiet: Double) {
        guard let from = support.map({ $0 + "/Leaving" }) else { return }
        for one in Files.names(from).map({ from + "/" + $0 }) {
            let last = ([one] + Files.names(one).map { one + "/" + $0 }).compactMap { Files.version($0)?.written }.max() ?? 0
            if Double(last) / 1e9 <= Date.now.timeIntervalSince1970 - quiet, let to = try? bin(one) { note(to) }
        }
    }

    // MARK: 30 days

    private static let lock = NSLock()
    private var list: String? { support.map { $0 + "/kept.jsonl" } }
    /// Remembers what was put away. Only what's on this list is ever cleared, so nobody else's things in the Trash are touched.
    func note(_ path: String, at: Date = .now) {
        guard let list, let v = Files.version(path) else { return }
        Keep.lock.withLock { Files.append(["path": .string(path), "node": .number(Double(v.node)), "at": .number(at.timeIntervalSince1970)], to: list) }
    }
    /// A command's old versions are in this folder now.
    func kept(_ shelf: String) { if !isMacs { note(shelf) } }
    /// Clears what MacBridge itself put away longer ago than this. A thing that was moved, or replaced by another, stays.
    func clear(days: Double) {
        guard let list else { return }
        Keep.lock.withLock {
            let old = Date.now.timeIntervalSince1970 - days * 86_400, all = Files.lines(list), rest = all.filter { $0["at"].number ?? 0 >= old }
            guard rest.count < all.count else { return }
            for p in all where p["at"].number ?? 0 < old {
                guard let path = p["path"].string, let v = Files.version(path), Double(v.node) == p["node"].number else { continue }
                try? FileManager.default.removeItem(atPath: path)
                var up = (path as NSString).deletingLastPathComponent       // the day, then the agent, when they're empty now
                while up.count > trash.count, Places.inside(up, trash), rmdir(up) == 0 { up = (up as NSString).deletingLastPathComponent }
            }
            try? rest.reduce(Data()) { $0 + $1.line + [10] }.write(to: URL(fileURLWithPath: list), options: .atomic); chmod(list, 0o600)
        }
    }
}

/// An instant copy of a project, taken before a command runs. Afterwards, whatever the command deleted or replaced moves to the trash, however it was done:
/// rm, a Python script, or a stray ">". The copy is kept ready for a few minutes, so the next command in the same project only copies what changed.
final class Before: @unchecked Sendable {
    struct Changes: Sendable, Equatable { var added = 0, changed = 0, removed = 0; var kept: String?; var names: [String] = []; var total: Int { added + changed + removed } }

    let root: String
    private(set) var copy: String
    private let key: String
    /// What the copy holds: every file, and which version of it.
    private var files: [String: Files.Version] = [:], note: Note, rested = Date.now
    private static let lock = NSLock()
    nonisolated(unsafe) private static var ready: [String: Before] = [:]

    /// What a copy belongs to. It's written on the copy itself, so its work can be finished even after MacBridge stopped in the middle of a command.
    struct Note {
        var root: String, agent: String, topic: String, time: Int64 = 0, group: pid_t = 0, born = 0
        private static let mark = "com.inakhiya.macbridge.before"
        init(root: String, agent: String, topic: String) { self.root = root; self.agent = agent; self.topic = topic }
        init?(on copy: String) {
            var d = Data(count: 65_536); let n = d.withUnsafeMutableBytes { getxattr(copy, Note.mark, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
            guard n > 0, let j = JSON.parse(d.prefix(n)), let root = j["root"].string, let agent = j["agent"].string, let topic = j["topic"].string else { return nil }
            // 1.0.5 and 1.0.6 wrote the time in two parts.
            self.init(root: root, agent: agent, topic: topic); time = j["time"].string.flatMap(Int64.init) ?? Int64(j["second"].int ?? 0) * 1_000_000_000 + Int64(j["nano"].int ?? 0); group = pid_t(j["group"].int ?? 0); born = j["born"].int ?? 0
        }
        func write(on copy: String) {
            let d = JSON.object(["root": .string(root), "agent": .string(agent), "topic": .string(topic), "time": .string("\(time)"), "group": .number(Double(group)), "born": .number(Double(born))]).line
            _ = d.withUnsafeBytes { setxattr(copy, Note.mark, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        }
    }

    init(root: String, store: String, agent: String, topic: String) throws {
        self.root = root; key = store + "|" + root; note = Note(root: root, agent: agent, topic: topic); let name = store + "/" + UUID().uuidString
        let old = Before.lock.withLock { Before.ready.removeValue(forKey: store + "|" + root) }; var half = name + ".new"      // a copy only loses this ending when it's whole
        copy = name
        if let old, old.refresh() { half = old.copy; files = old.files } else {
            old?.drop(); try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            files = Before.walk(root)
            do { try Before.cloneTree(root, half, depth: 0) } catch { try? FileManager.default.removeItem(atPath: half); throw error }
        }
        note.time = Int64(clock_gettime_nsec_np(CLOCK_REALTIME)); note.write(on: half)
        guard rename(half, copy) == 0 else { throw Refusal("Couldn't make a safety copy of \((root as NSString).lastPathComponent).") }
    }
    /// The command has started, in this process group.
    func runs(_ group: pid_t) { note.group = group; note.born = Before.born(group); note.write(on: copy) }
    /// When a process started, or 0 when it's gone.
    static func born(_ id: pid_t) -> Int {
        var i = proc_bsdinfo(); return proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? Int(i.pbi_start_tvsec) : 0
    }

    // MARK: Kept ready

    /// Brings a copy that was kept ready up to date. False when it can't be trusted any more.
    private func refresh() -> Bool {
        let now = Before.walk(root)
        for rel in files.keys where now[rel] == nil { unlink(copy + "/" + rel) }
        for (rel, v) in now where files[rel] != v {
            let to = copy + "/" + rel
            do { if Files.isThere(to) { try FileManager.default.removeItem(atPath: to) } else { try Keep.makeFolder(for: to) }; try Keep.clone(root + "/" + rel, to) } catch { return false }
        }
        files = now; return true
    }
    /// The command is done. The copy waits for the next one.
    func rest() {
        let to = copy + ".ready"; guard files.count < 100_000, rename(copy, to) == 0 else { return drop() }
        copy = to; rested = .now; Before.lock.withLock { Before.ready.updateValue(self, forKey: key) }?.drop()
    }
    private func drop() { let gone = copy + ".done"; rename(copy, gone); DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(atPath: gone) } }
    /// Clears copies that nobody needed for a while.
    static func clear(quiet: Double) {
        lock.withLock { () -> [Before] in let old = ready.filter { $0.value.rested.timeIntervalSinceNow <= -quiet }; old.keys.forEach { ready[$0] = nil }; return Array(old.values) }.forEach { try? FileManager.default.removeItem(atPath: $0.copy) }
    }

    // MARK: Looking and copying

    /// Folders that a tool fills again by itself, such as downloaded packages. They aren't copied.
    static func isGenerated(_ folder: String) -> Bool {
        let name = (folder as NSString).lastPathComponent, up = (folder as NSString).deletingLastPathComponent
        if let proof = ["node_modules": "package.json", "target": "Cargo.toml", ".build": "Package.swift"][name] { return Files.isThere(up + "/" + proof) }
        return [".next", ".godot", "__pycache__", "DerivedData"].contains(name) || Files.isThere(folder + "/pyvenv.cfg")
    }
    /// Every file under `root` and which version it is, without generated folders.
    static func walk(_ root: String) -> [String: Files.Version] {
        var out: [String: Files.Version] = [:]
        Files.walk(root, into: { !isGenerated(root + "/" + $0) }) { rel, folder, v in if !folder, !rel.hasSuffix("/.DS_Store"), rel != ".DS_Store" { out[rel] = v }; return true }
        return out
    }
    private static func cloneTree(_ from: String, _ to: String, depth: Int) throws {
        guard depth < 3 else { return try Keep.clone(from, to) }
        try FileManager.default.createDirectory(atPath: to, withIntermediateDirectories: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: from) {
            let a = from + "/" + name, b = to + "/" + name; var s = stat(); guard lstat(a, &s) == 0 else { continue }
            switch s.st_mode & S_IFMT {
            case S_IFDIR: if !isGenerated(a) { if name == ".git" { try Keep.clone(a, b) } else { try cloneTree(a, b, depth: depth + 1) } }
            case S_IFREG, S_IFLNK: try Keep.clone(a, b)
            default: break
            }
        }
    }

    // MARK: Afterwards

    /// Compares now with before, and moves everything that would be lost to the trash.
    func settle(_ keep: Keep, topic: String) -> Changes {
        let now = Before.walk(root); var out = Changes(), lost: [String] = [], places: [UInt64: String]?
        func inGit(_ rel: String) -> Bool { rel.hasPrefix(".git/") || rel.contains("/.git/") }
        func same(_ rel: String, _ old: String) -> Bool { FileManager.default.contentsEqual(atPath: root + "/" + rel, andPath: copy + "/" + old) }
        for (rel, was) in files where !inGit(rel) {
            if let v = now[rel] { if v != was, !same(rel, rel) { out.changed += 1; lost.append(rel) }; continue }
            if places == nil { places = Dictionary(now.map { ($1.node, $0) }) { a, _ in a } }
            // A moved file is still here, unless something was written into it afterwards.
            if was.node != 0, let to = places?[was.node], let v = now[to], v.size == was.size && v.written == was.written || same(to, rel) { continue }
            out.removed += 1; lost.append(rel)
        }
        out.names = lost + now.keys.filter { files[$0] == nil && !inGit($0) }; out.added = out.names.count - lost.count; out.names.sort()
        if files[".git/HEAD"] != nil, ["HEAD", "objects", "refs"].contains(where: { !Files.isThere(root + "/.git/" + $0) }) { lost.append(".git"); out.removed += 1 }
        if !lost.isEmpty {
            let shelf = Keep.free(keep.shelf(topic)); out.kept = shelf
            for rel in lost where Files.isThere(copy + "/" + rel) {
                let to = shelf + "/" + rel; try? Keep.makeFolder(for: to)
                if rename(copy + "/" + rel, to) != 0 { try? FileManager.default.copyItem(atPath: copy + "/" + rel, toPath: to) }
                files[rel] = nil; if rel == ".git" { files = files.filter { !$0.key.hasPrefix(".git/") } }
            }
            keep.kept(shelf)
        }
        return out
    }
    /// Finishes a copy that stayed behind because MacBridge stopped in the middle of a command. What the command replaced or deleted still goes to the trash.
    static func finish(_ copy: String, again: Double = 5, _ keep: @escaping @Sendable (String) -> Keep) {
        if [".new", ".done", ".ready"].contains(where: copy.hasSuffix) { try? FileManager.default.removeItem(atPath: copy); return }   // never used, or already settled
        guard let note = Note(on: copy) else { _ = try? keep("MacBridge").remove(copy, topic: "Left over"); return }   // from 1.0.4 or older: it doesn't say whose it is
        let now = born(note.group)                       // after a restart of the Mac, the number can belong to something else
        if note.group > 1, kill(-note.group, 0) == 0, now == 0 || now == note.born {   // the command outlived MacBridge and still works
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + again) { finish(copy, again: again, keep) }; return
        }
        let b = Before(left: copy, note); _ = b.settle(keep(note.agent), topic: note.topic); b.drop()
    }
    /// A copy from before. A file that wasn't touched since then is still the one it was. For the others nothing is known, so they're compared.
    private init(left copy: String, _ note: Note) {
        self.copy = copy; self.note = note; root = note.root; key = ""; let now = Before.walk(root)
        for rel in Before.walk(copy).keys { files[rel] = now[rel].flatMap { $0.changed < note.time ? $0 : nil } ?? Files.Version(node: 0, size: 0, written: 0, changed: 0) }
    }
}
extension timespec { var whole: Int64 { Int64(tv_sec) * 1_000_000_000 + Int64(tv_nsec) } }
