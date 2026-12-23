import Foundation

/// Nothing an agent removes or replaces is lost: the old version goes to the trash folder first.
public struct Keep: Sendable {
    public let trash: String, agent: String
    public init(trash: String, agent: String) { self.trash = trash; self.agent = agent }

    static func stamp(_ format: String, _ date: Date = .now) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = format
        return f.string(from: date)
    }
    /// trash/Ada/22-12-2026/14-05 Website
    func shelf(_ topic: String) -> String { "\(trash)/\(agent)/\(Keep.stamp("dd-MM-yyyy"))/\(Keep.stamp("HH-mm")) \(topic.isEmpty ? "Files" : topic)" }

    static func free(_ path: String) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return path }
        let u = path as NSString, ext = u.pathExtension, base = u.deletingPathExtension
        var n = 2
        while true {
            let p = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !FileManager.default.fileExists(atPath: p) { return p }
            n += 1
        }
    }
    static func makeFolder(for file: String) throws {
        try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    }

    /// Moves a file or folder into the trash and says where it went.
    @discardableResult func remove(_ path: String, topic: String) throws -> String {
        let to = Keep.free(shelf(topic) + "/" + (path as NSString).lastPathComponent)
        try Keep.makeFolder(for: to)
        try FileManager.default.moveItem(atPath: path, toPath: to)
        return to
    }
    /// Keeps a copy of a file that's about to be replaced. On an Apple disk this takes no time and no space.
    @discardableResult func copy(_ path: String, topic: String) throws -> String {
        let to = Keep.free(shelf(topic) + "/" + (path as NSString).lastPathComponent)
        try Keep.makeFolder(for: to)
        try Keep.clone(path, to)
        return to
    }
    static func clone(_ from: String, _ to: String) throws {
        if clonefile(from, to, UInt32(CLONE_NOFOLLOW)) != 0 { try FileManager.default.copyItem(atPath: from, toPath: to) }
    }
}

/// An instant copy of a project, taken before a command runs. Afterwards, whatever the command deleted or
/// replaced moves to the trash, however it was done: rm, a Python script, or a stray ">".
final class Before: @unchecked Sendable {
    struct Changes: Sendable, Equatable { var added = 0, changed = 0, removed = 0; var kept: String?; var names: [String] = []
        var total: Int { added + changed + removed } }

    let root: String, copy: String
    private let inodes: [String: UInt64]
    private let note: Note

    /// What a copy belongs to. It's written on the copy itself, so its work can be finished even after MacBridge stopped in the middle of a command.
    struct Note: Codable {
        var root: String, agent: String, topic: String, second = 0, nano = 0, group: pid_t = 0, born = 0
        private static let mark = "com.inakhiya.macbridge.before"
        init(root: String, agent: String, topic: String) { self.root = root; self.agent = agent; self.topic = topic }
        init?(on copy: String) {
            var d = Data(count: 65_536)
            let n = d.withUnsafeMutableBytes { getxattr(copy, Note.mark, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
            guard n > 0, let me = try? JSONDecoder().decode(Note.self, from: d.prefix(n)) else { return nil }
            self = me
        }
        func write(on copy: String) {
            guard let d = try? JSONEncoder().encode(self) else { return }
            _ = d.withUnsafeBytes { setxattr(copy, Note.mark, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        }
    }

    init(root: String, store: String, agent: String, topic: String) throws {
        self.root = root; var note = Note(root: root, agent: agent, topic: topic)
        copy = store + "/" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var list: [String: UInt64] = [:]
        Before.walk(root) { list[$0] = $1.st_ino }
        inodes = list
        let half = copy + ".new"          // a copy only loses this ending when it's whole
        do { try Before.cloneTree(root, half, depth: 0) } catch { try? FileManager.default.removeItem(atPath: half); throw error }
        var now = timespec(); clock_gettime(CLOCK_REALTIME, &now); note.second = now.tv_sec; note.nano = now.tv_nsec
        note.write(on: half); rename(half, copy); self.note = note
    }
    /// The command has started, in this process group.
    func runs(_ group: pid_t) { var n = note; n.group = group; n.born = Before.born(group); n.write(on: copy) }
    /// When a process started, or 0 when it's gone.
    static func born(_ id: pid_t) -> Int {
        var i = proc_bsdinfo()
        return proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? Int(i.pbi_start_tvsec) : 0
    }

    /// Folders that a tool fills again by itself, such as downloaded packages. They aren't copied.
    static func isGenerated(_ folder: String) -> Bool {
        let name = (folder as NSString).lastPathComponent, up = (folder as NSString).deletingLastPathComponent
        func has(_ p: String) -> Bool { access(p, F_OK) == 0 }
        switch name {
        case "node_modules": return has(up + "/package.json")
        case "target": return has(up + "/Cargo.toml")
        case ".build": return has(up + "/Package.swift")
        case ".next", ".godot", "__pycache__", "DerivedData": return true
        default: return has(folder + "/pyvenv.cfg")
        }
    }

    private static func cloneTree(_ from: String, _ to: String, depth: Int) throws {
        guard depth < 3 else { return try Keep.clone(from, to) }
        try FileManager.default.createDirectory(atPath: to, withIntermediateDirectories: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: from) {
            let a = from + "/" + name, b = to + "/" + name
            var s = stat()
            guard lstat(a, &s) == 0 else { continue }
            if s.st_mode & S_IFMT == S_IFDIR {
                if isGenerated(a) { continue }
                if name == ".git" { try Keep.clone(a, b) } else { try cloneTree(a, b, depth: depth + 1) }
            } else if s.st_mode & S_IFMT == S_IFREG || s.st_mode & S_IFMT == S_IFLNK { try Keep.clone(a, b) }
        }
    }

    /// Every file under `root`, without generated folders and without the insides of .git.
    static func walk(_ root: String, _ each: (String, stat) -> Void) {
        func go(_ folder: String, _ rel: String) {
            guard let d = opendir(folder) else { return }
            defer { closedir(d) }
            while let e = readdir(d) {
                let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
                if name == "." || name == ".." || name == ".DS_Store" { continue }
                let path = folder + "/" + name, r = rel.isEmpty ? name : rel + "/" + name
                var s = stat()
                guard lstat(path, &s) == 0 else { continue }
                if s.st_mode & S_IFMT == S_IFDIR { if name != ".git", !isGenerated(path) { go(path, r) } } else { each(r, s) }
            }
        }
        go(root, "")
    }

    /// Compares now with before, and moves everything that would be lost to the trash.
    func settle(_ keep: Keep, topic: String) -> Changes { Before.settle(copy, note, inodes, keep, topic) }

    /// Finishes a copy that stayed behind because MacBridge stopped in the middle of a command. What the command replaced or deleted still goes to the trash.
    static func finish(_ copy: String, trash: String) {
        if copy.hasSuffix(".new") || copy.hasSuffix(".done") { try? FileManager.default.removeItem(atPath: copy); return }   // never used, or already settled
        guard let note = Note(on: copy) else { _ = try? Keep(trash: trash, agent: "MacBridge").remove(copy, topic: "Left over"); return }   // from 1.0.4 or older: it doesn't say whose it is
        let now = born(note.group)                       // after a restart of the Mac, the number can belong to something else
        if note.group > 1, kill(-note.group, 0) == 0, now == 0 || now == note.born {   // the command outlived MacBridge and still works
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { finish(copy, trash: trash) }; return
        }
        var files: [String: UInt64] = [:]
        walk(copy) { rel, _ in files[rel] = 0 }          // 0 is nobody's number, so a moved file is kept once more rather than lost
        _ = settle(copy, note, files, Keep(trash: trash, agent: note.agent), note.topic)
    }

    private static func settle(_ copy: String, _ note: Note, _ inodes: [String: UInt64], _ keep: Keep, _ topic: String) -> Changes {
        let root = note.root
        var out = Changes(), now: [String: stat] = [:], present = Set<UInt64>()
        Before.walk(root) { now[$0] = $1; present.insert($1.st_ino) }
        var lost: [String] = []
        for (rel, inode) in inodes {
            guard let s = now[rel] else {
                if !present.contains(inode) { out.removed += 1; out.names.append(rel); lost.append(rel) }   // moved files are still here
                continue
            }
            let touched = (s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec) >= (note.second, note.nano)
            if touched, !FileManager.default.contentsEqual(atPath: root + "/" + rel, andPath: copy + "/" + rel) {
                out.changed += 1; out.names.append(rel); lost.append(rel)
            }
        }
        for rel in now.keys where inodes[rel] == nil { out.added += 1; out.names.append(rel) }
        if access(copy + "/.git", F_OK) == 0, access(root + "/.git/HEAD", F_OK) != 0 { lost.append(".git"); out.removed += 1 }
        if !lost.isEmpty {
            let shelf = Keep.free(keep.shelf(topic))
            for rel in lost where access(copy + "/" + rel, F_OK) == 0 {
                let to = shelf + "/" + rel
                try? Keep.makeFolder(for: to)
                if rename(copy + "/" + rel, to) != 0 { try? FileManager.default.copyItem(atPath: copy + "/" + rel, toPath: to) }
            }
            out.kept = shelf
        }
        out.names.sort()
        let old = copy + ".done"; rename(copy, old)
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(atPath: old) }
        return out
    }
}
