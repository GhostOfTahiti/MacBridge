import Foundation

extension Settings {
    public struct Assignment: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable { case write, `private` }
        public let path: String, agent: UUID, mode: Mode
        public init(path: String, agent: UUID, mode: Mode) {
            self.path = path; self.agent = agent; self.mode = mode
        }
    }

    /// macOS locates a candidate by file ID. Only the same directory on the same volume qualifies.
    struct Folder: Codable, Equatable, Sendable {
        struct Identity: Codable, Equatable, Sendable {
            let volume: String, node: UInt64, seconds: Int, nanos: Int
            init?(_ path: String) {
                var s = stat()
                guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR,
                      let volume = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return nil }
                self.volume = volume; node = s.st_ino; seconds = s.st_birthtimespec.tv_sec; nanos = s.st_birthtimespec.tv_nsec
            }
        }
        let identity: Identity, device: Int32, kind: Int32
        init?(_ path: String) {
            var fs = statfs()
            guard let id = Identity(path), statfs(path, &fs) == 0, Identity(path) == id else { return nil }
            identity = id; (device, kind) = fs.f_fsid.val
        }
        func moved() -> String? {
            var fs = fsid_t(val: (device, kind)), bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fsgetpath(&bytes, bytes.count, &fs, identity.node) > 0,
                  let raw = bytes.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }) else { return nil }
            let path = Places.real(raw, home: "/")
            return Identity(path) == identity ? path : nil
        }
    }

    static func fixed(_ line: String, home: String) -> String {
        let path = line.components(separatedBy: "/{")[0]
        return path.hasPrefix("~/") ? home + path.dropFirst() : path
    }

    /// Keep the original identity even if another folder appears in its place.
    public mutating func rememberFolders(home: String = NSHomeDirectory()) {
        let lines = Set(work + guarded.map(\.path) + secret + (own ?? []) + (assignments ?? []).map(\.path))
        var saved = folders?.filter { lines.contains($0.key) } ?? [:]
        for line in lines where saved[line] == nil {
            let path = Self.fixed(line, home: home)
            guard path.hasPrefix("/"), Places.real(path, home: home) == path else { continue }
            saved[line] = Folder(path)
        }
        folders = saved.isEmpty ? nil : saved
    }

    public func suggestedMove(for line: String, home: String = NSHomeDirectory()) -> String? {
        let old = Self.fixed(line, home: home)
        guard let folder = folders?[line], let new = folder.moved(), old != new else { return nil }
        let suffix = line.dropFirst(line.components(separatedBy: "/{")[0].count)
        return (new.hasPrefix(home + "/") ? "~" + new.dropFirst(home.count) : new) + suffix
    }
}

extension Settings {
    /// Older versions ignore assignments. Leave their strongest equivalent rules behind
    /// so a rollback still requires approval. Preserve any independent owner rules.
    private var legacyGuards: [Guarded] {
        (assignments ?? []).filter { $0.mode == .write }.map { Guarded(path: $0.path, label: "a reserved folder") }
    }
    private var legacySecrets: [String] { (assignments ?? []).filter { $0.mode == .private }.map(\.path) }
    var forDisk: Settings {
        var copy = self
        copy.guarded += legacyGuards; copy.secret += legacySecrets
        return copy
    }
    var fromDisk: Settings {
        var copy = self
        if guarded.suffix(legacyGuards.count).elementsEqual(legacyGuards) { copy.guarded.removeLast(legacyGuards.count) }
        if secret.suffix(legacySecrets.count).elementsEqual(legacySecrets) { copy.secret.removeLast(legacySecrets.count) }
        return copy
    }
}

/// One row edits one rule, even when other rules cover the very same path.
public struct FileRule: Equatable, Sendable {
    public enum Kind: String, Sendable { case new, reserved, guarded, secret, work, own }
    public let line: String, path: String, kind: Kind, move: String?
    public let assignment: Settings.Assignment?
    private let folder: Settings.Folder?, file: Files.Version?
    public var isFolder: Bool { folder != nil }
    public var available: Bool { isFolder || file != nil }

    init(_ line: String, _ kind: Kind, _ s: Settings, _ home: String) {
        self.line = line; self.kind = kind
        path = line.hasPrefix("~/") ? home + line.dropFirst() : line
        assignment = kind == .reserved ? s.assignments?.first { $0.path == line } : nil
        move = s.suggestedMove(for: line, home: home)
        let at = Settings.fixed(move ?? line, home: home)
        let direct = at.hasPrefix("/") && at != "/" && Places.real(at, home: home) == at &&
            Plain.clean(at, 1024) == at && Places.line(at, home: home, allowFile: true) == at
        let found = direct ? Settings.Folder(at) : nil
        let original = s.folders?[line]
        folder = original == nil || found?.identity == original?.identity ? found : nil
        file = direct && found == nil && original == nil && !Files.isFolder(at) ? Files.version(at) : nil
    }

    public static func list(_ s: Settings, home: String) -> [FileRule] {
        var rows = (s.assignments ?? []).map { FileRule($0.path, .reserved, s, home) }
        rows += s.guarded.map { FileRule($0.path, .guarded, s, home) }
        rows += s.secret.map { FileRule($0, .secret, s, home) }
        rows += s.work.map { FileRule($0, .work, s, home) }.filter { $0.move != nil }
        rows += (s.own ?? []).map { FileRule($0, .own, s, home) }.filter { $0.move != nil }
        return rows
    }

    public static func pick(_ path: String, in s: Settings, home: String) throws -> FileRule {
        let selected = FileRule(path, .new, s, home)
        guard selected.available, !path.contains("{"), !path.contains("}"), path.hasPrefix("/"),
              selected.move == nil else { throw Refusal("Choose the original file or folder, without a shortcut.") }
        return selected
    }

    public enum Action: Sendable { case reserve(UUID, Settings.Assignment.Mode), protect(Bool), relocate, stop }

    /// Rebuild the proposal after Touch ID. Neither a replacement path nor a replacement card can inherit it.
    public func applying(_ action: Action, to s: Settings, team: [Agent], home: String) throws -> Settings {
        let changed = Refusal("Something changed. Select the item again.")
        guard self == FileRule(line, kind, s, home) else { throw changed }
        var next = s
        switch kind {
        case .reserved: next.assignments?.removeAll { $0.path == line }
        case .guarded: next.guarded.removeAll { $0.path == line }
        case .secret: next.secret.removeAll { $0 == line }
        case .new, .own, .work: break
        }
        func reserve(_ destination: String, _ id: UUID, _ mode: Settings.Assignment.Mode) throws {
            let at = Settings.fixed(destination, home: home)
            guard team.filter({ $0.stableID == id }).count == 1, team.contains(where: { $0.stableID == id && !$0.makers.isEmpty }) else { throw changed }
            for other in next.assignments ?? [] {
                let root = Settings.fixed(other.path, home: home)
                if Places.inside(at, root) || Places.inside(root, at) { throw Refusal("This overlaps another reserved folder. Check its rule first.") }
            }
            next.assignments = (next.assignments ?? []) + [.init(path: destination, agent: id, mode: mode)]
        }
        switch action {
        case .stop:
            guard [.reserved, .guarded, .secret].contains(kind) else { throw changed }
        case .reserve(let id, let mode):
            guard [.new, .reserved].contains(kind), move == nil, isFolder else { throw changed }
            if assignment?.agent == id && assignment?.mode == mode { return s }
            try reserve(line, id, mode)
        case .protect(let secret):
            guard [.new, .guarded, .secret].contains(kind), move == nil, available else { throw changed }
            if kind == (secret ? .secret : .guarded) { return s }
            let existing = secret ? next.secret : next.guarded.map(\.path)
            guard !existing.contains(where: { Settings.fixed($0, home: home) == path }) else { throw Refusal("That rule is already in place.") }
            if secret { next.secret.append(line) }
            else { next.guarded.append(.init(path: line, label: "your " + (path as NSString).lastPathComponent)) }
        case .relocate:
            guard let move, isFolder else { throw changed }
            switch kind {
            case .reserved:
                guard let assignment else { throw changed }
                try reserve(move, assignment.agent, assignment.mode)
            case .guarded:
                guard var rule = s.guarded.first(where: { $0.path == line }) else { throw changed }
                rule.path = move; next.guarded.append(rule)
            case .secret: next.secret.append(move)
            case .work: next.work = s.work.map { $0 == line ? move : $0 }
            case .own: next.own = s.own?.map { $0 == line ? move : $0 }
            case .new: throw changed
            }
        }
        if next.assignments?.isEmpty == true { next.assignments = nil }
        next.rememberFolders(home: home)
        if let folder, case .reserve = action, next.folders?[line] != folder { throw changed }
        if let move, case .relocate = action, next.folders?[move] != folder { throw changed }
        return next
    }
}

extension FileRule {
    private init(example: String, kind: Kind, agent: UUID? = nil, move: String? = nil) {
        path = "~/Documents/" + example; line = path; self.kind = kind; self.move = move
        assignment = agent.map { Settings.Assignment(path: "~/Documents/" + example, agent: $0, mode: .write) }
        folder = nil; file = nil
    }
    public static func examples(_ agent: UUID?) -> [FileRule] {
        [.init(example: "Field guides", kind: .reserved, agent: agent), .init(example: "Budget.xlsx", kind: .guarded),
         .init(example: "Archive", kind: .work, move: "~/Desktop/Archive")]
    }
}
