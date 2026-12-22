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
    private let start: timespec
    private let inodes: [String: UInt64]

    init(root: String, store: String) throws {
        self.root = root
        copy = store + "/" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var list: [String: UInt64] = [:]
        Before.walk(root) { list[$0] = $1.st_ino }
        inodes = list
        try Before.cloneTree(root, copy, depth: 0)
        var now = timespec(); clock_gettime(CLOCK_REALTIME, &now); start = now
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
    func settle(_ keep: Keep, topic: String) -> Changes {
        var out = Changes(), now: [String: stat] = [:], present = Set<UInt64>()
        Before.walk(root) { now[$0] = $1; present.insert($1.st_ino) }
        var lost: [String] = []
        for (rel, inode) in inodes {
            guard let s = now[rel] else {
                if !present.contains(inode) { out.removed += 1; out.names.append(rel); lost.append(rel) }   // moved files are still here
                continue
            }
            let touched = (s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec) >= (start.tv_sec, start.tv_nsec)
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
        let old = copy
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(atPath: old) }
        return out
    }
}
