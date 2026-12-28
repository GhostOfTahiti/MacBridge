import Foundation

extension Ask {
    public enum FileReview: Sendable {
        public struct File: Sendable {
            public let name: String, contents: String
        }
        case files(folder: String, files: [File])
        case hour(folder: String, maker: String)

        var full: String {
            switch self {
            case let .files(folder, files):
                return files.map { "\(folder)/\($0.name)\n" + Files.change(nil, $0.contents) }.joined(separator: "\n\n")
            case let .hour(folder, maker):
                return "Create and edit ordinary files for one hour through \(maker).\n\(folder)\nNo subfolders, private or protected files, links, moves, deletions or commands. Pausing the agent or shutting the gate ends the hour."
            }
        }
    }

    package static func sampleFileReview(hour: Bool) -> Ask {
        let folder = "~/Documents/Lighthouse/Field guides"
        let review: FileReview = hour ? .hour(folder: folder, maker: "ChatGPT") : .files(folder: folder, files: [
            .init(name: "Arrival.md", contents: "Arriving at the lighthouse\n\nTake the coastal path from the village. At the stone wall, turn toward the sea."),
            .init(name: "The lantern.md", contents: "The lantern room\n\nThe spiral staircase ends at the lens. Look for the brass fittings along the rail."),
            .init(name: "Tide notes.md", contents: "At low tide\n\nThe old landing comes into view just below the tower.")
        ])
        return Ask(id: "sample-files", agent: "Ada", title: hour ? "create and edit files for one hour" : "create 3 new files", quote: folder, note: "",
                   why: hour ? "I’ll revise these drafts as the editor sends changes." : "You asked me to put the three drafts together for the editor.",
                   full: review.full, fileReview: review, made: .now, until: nil)
    }
}

/// A path alone would let a replacement folder inherit a yes.
struct FileDestination: Sendable, Equatable {
    let path: String, identity: Settings.Folder.Identity

    static func direct(_ raw: String, _ p: Places) -> String? {
        let path = raw.hasPrefix("~/") ? p.home + raw.dropFirst() : raw
        guard path.hasPrefix("/"), !path.contains("\0"), Plain.clean(path, 1024) == path,
              p.full(path) == path else { return nil }
        return path
    }

    init(_ raw: String, _ p: Places) throws {
        guard let path = Self.direct(raw, p), p.read(path) == .free,
              !Places.inside(path, p.trash), !p.guarded.contains(where: { Places.inside(path, $0.path) }),
              let id = Settings.Folder.Identity(path) else { throw Refusal("Use the full path of an ordinary folder that exists, without shortcuts.") }
        self.path = path; identity = id
    }

    func check(_ file: String, in p: Places, new: Bool) throws {
        let leaf = (file as NSString).lastPathComponent
        guard file == path + "/" + leaf, !leaf.hasPrefix("."), !leaf.contains(":"),
              !leaf.lowercased().hasSuffix(".xlsx"), Self.direct(file, p) == file,
              p.read(file) == .free, !Places.inside(file, p.trash),
              !p.guarded.contains(where: { Places.inside(file, $0.path) || Places.inside($0.path, file) })
        else { throw Refusal("Only ordinary files directly in this folder are allowed.") }
        if case .never(let reason) = p.write(file) { throw Refusal(reason) }
        var s = stat()
        if lstat(file, &s) == 0 {
            guard !new, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1, s.st_mode & 0o111 == 0 else {
                throw Refusal("Use a new file name. Links and executable files aren't allowed.")
            }
        } else if !new || errno != ENOENT { throw Refusal("Couldn't check the file.") }
    }

    /// Create relative to the checked directory. Never replace a late arrival or follow a shortcut.
    func create(_ file: String, _ data: Data) throws {
        let dir = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard dir >= 0 else { throw Refusal("Couldn't open the folder.") }
        defer { close(dir) }
        var s = stat(), here = stat()
        guard fstat(dir, &s) == 0, lstat(path, &here) == 0, s.st_dev == here.st_dev,
              s.st_ino == here.st_ino, Settings.Folder.Identity(path) == identity else { throw Refusal("The folder changed.") }
        let temp = ".\(UUID().uuidString).tmp", leaf = (file as NSString).lastPathComponent
        let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Refusal("Couldn't make a temporary file.") }
        defer { close(fd) }
        guard Connect.write(data, to: fd), fchmod(fd, 0o644) == 0, Settings.Folder.Identity(path) == identity,
              renameatx_np(dir, temp, dir, leaf, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            unlinkat(dir, temp, 0); throw Refusal("Couldn't create \(file). Nothing was replaced.")
        }
    }
}

struct FileHour: Sendable, Equatable {
    let agent: String, maker: Maker, folder: FileDestination, until: Date
}

extension Toolbox.Caller {
    /// Only suggest a real personal destination, never a placeholder or somebody else's folder.
    func guideCreation(in folder: String) throws {
        guard why.isEmpty else { return }
        var personal = settings
        personal.work = settings.work.filter { $0.contains("{agent}") }
        let mine = Places(personal, agent: name, home: places.home, support: places.support, stableID: me.stableID)
        let choices = mine.work.filter { root in
            let probe = root + "/New File.txt"
            return places.work.contains(root) && places.write(probe) == .free && places.full(probe) == probe
        }
        let app = choices.first { $0.split(separator: "/").contains { Places.fold(String($0)) == Places.fold(maker.app) } }
        guard let first = app ?? choices.first(where: Files.isFolder) ?? choices.first else { return }
        throw Refusal("You can create files in \(short(first)) without asking. If it needs to go in \(short(folder)), say who asked for that location and why in `why`.")
    }

    @MainActor private func current(_ rules: Int) throws -> Places {
        try gate.still(name, stamp)
        guard gate.fileRevision(me) == rules, gate.settings == settings, let card = gate.team.first(where: { $0.stableID == me.stableID }),
              card.id == me.id, card.stableID == me.stableID, !card.resting, card.powers.contains(.files),
              card.makers.contains(maker) else { throw Refusal("The permissions changed. Try again.") }
        return gate.places(for: name, stableID: me.stableID) // Even a developer's file hour stops at developer-only folders.
    }

    @MainActor func fileHour(_ a: JSON) async throws -> [Content] {
        guard !why.isEmpty, let raw = a["folder"].string else { throw Refusal("Give the folder and why you need an hour.") }
        let rules = gate.fileRevision(me), p = try current(rules), folder = try FileDestination(raw, p)
        let child = folder.path + "/New File.txt"
        guard case .ask = p.write(child), p.read(child) == .free else { throw Refusal("Choose an ordinary folder outside your free folders.") }
        let review = Ask.FileReview.hour(folder: folder.path, maker: Plain.shown(maker.words))
        try await pass(.ask("create and edit files for one hour"), quote: folder.path, note: "Only here through \(maker.words). No subfolders or deletions.", full: review.full, fileReview: review)
        let fresh = try current(rules)
        guard try FileDestination(raw, fresh) == folder, case .ask = fresh.write(child), fresh.read(child) == .free else { throw Refusal("The folder changed.") }
        let hour = FileHour(agent: name, maker: maker, folder: folder, until: gate.time.now().addingTimeInterval(3600))
        gate.fileHours[me.id] = hour
        let id = me.id, clock = gate.time
        Task { [weak gate] in
            await clock.wait(max(0, hour.until.timeIntervalSince(clock.now())))
            if gate?.fileHours[id] == hour { gate?.fileHours[id] = nil }
        }
        try gate.finish(self, "got one hour to create and edit files", folder.path)
        return [.text("One hour to create and edit ordinary files directly in \(folder.path) through \(maker.words).")]
    }

    @MainActor func hour(for raw: String, path: String) -> FileHour? {
        guard let h = gate.fileHours[me.id], h.maker == maker, h.agent == name else { return nil }
        guard h.until > gate.time.now(), let p = try? current(gate.fileRevision(me)),
              (try? FileDestination(h.folder.path, p)) == h.folder else { gate.fileHours[me.id] = nil; return nil }
        guard FileDestination.direct(raw, p) == path,
              (try? h.folder.check(path, in: p, new: !Files.isThere(path))) != nil else { return nil }
        return h
    }

    @MainActor func saveDuringHour(_ h: FileHour, _ data: Data, _ path: String, before: Files.Version?) throws -> [Content] {
        guard hour(for: path, path: path) == h, Files.version(path) == before else { throw Refusal("The file or permission changed.") }
        var kept: String?
        if let before {
            let draft = try Files.draft(data, for: path)
            do {
                if !scratch(path) { kept = try keep.copy(path, topic: places.place(path)) }
                guard hour(for: path, path: path) == h, Files.version(path) == before else { throw Refusal("The file or permission changed.") }
                try Files.swap(draft, path)
            } catch { unlink(draft); throw error }
        } else { try h.folder.create(path, data) }
        try gate.finish(self, "saved a file during its hour", path, saw: [path: Files.version(path)].compactMapValues { $0 }, touched: [path])
        return [.text("Saved \(short(path))." + (kept.map { " Old version: \(keep.place($0, places))" } ?? ""))]
    }

    @MainActor func createFiles(_ a: JSON) async throws -> [Content] {
        guard let raw = a["folder"].string, !a["files"].array.isEmpty else { throw Refusal("Give a folder and a list of new files.") }
        let rules = gate.fileRevision(me), p = try current(rules), folder = try FileDestination(raw, p)
        var seen = Set<[UInt8]>(), files: [(path: String, text: String)] = []
        for item in a["files"].array {
            guard case .object(let fields) = item, fields.count == 2, let leaf = item["name"].string,
                  !leaf.isEmpty, !leaf.contains("/"), let text = item["text"].string,
                  seen.insert(Places.fold(leaf)).inserted else { throw Refusal("Give each file one distinct name and its text.") }
            let path = folder.path + "/" + leaf
            try folder.check(path, in: p, new: true)
            files.append((path, text))
        }
        let paths = files.map(\.path), timed = hour(for: paths[0], path: paths[0])
        let free = paths.allSatisfy { p.write($0) == .free }
        if !free && timed == nil {
            try guideCreation(in: folder.path)
            let review = Ask.FileReview.files(folder: folder.path, files: files.map {
                .init(name: ($0.path as NSString).lastPathComponent, contents: Plain.shown($0.text))
            })
            try await pass(.ask(files.count == 1 ? "create one new file" : "create \(files.count) new files"), quote: folder.path,
                           note: "Nothing will be replaced.", full: review.full, fileReview: review)
        }
        let fresh = try current(rules)
        guard try FileDestination(raw, fresh) == folder else { throw Refusal("The folder changed.") }
        for path in paths {
            try folder.check(path, in: fresh, new: true)
            if free && fresh.write(path) != .free { throw Refusal("The rules changed.") }
        }
        var made: [String] = []
        do {
            for file in files {
                let live = try current(rules)
                try folder.check(file.path, in: live, new: true)
                if free && live.write(file.path) != .free { throw Refusal("The rules changed.") }
                if let timed, hour(for: file.path, path: file.path) != timed { throw Refusal("The hour ended.") }
                try folder.create(file.path, Data(file.text.utf8))
                made.append(file.path)
                try gate.finish(self, "created a file", file.path, saw: [file.path: Files.version(file.path)].compactMapValues { $0 }, touched: [file.path])
            }
        } catch {
            guard !made.isEmpty else { throw error }
            throw Refusal("Created only \(made.joined(separator: ", ")). \(error)")
        }
        return [.text("Created:\n" + paths.joined(separator: "\n"))]
    }
}
