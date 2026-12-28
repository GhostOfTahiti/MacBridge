import Foundation
import Testing
@testable import Bridge

@MainActor @Suite(.timeLimit(.minutes(2))) struct FolderTests {
    @Test(arguments: [Settings.Assignment.Mode.write, .private])
    func cardOwnsTheRule(_ mode: Settings.Assignment.Mode) throws {
        let w = try World(), g = w.gate, ann = try #require(g.agent("Ann")), id = try #require(ann.stableID)
        let folder = w.project + "/Sources", file = folder + "/b.txt"
        var s = g.settings
        s.assignments = [.init(path: folder, agent: id, mode: mode)]
        g.change(s)
        let owner = g.places(for: "Ann", stableID: id), other = Places(g.settings, agent: "Ann", home: g.person, developer: true)
        #expect(owner.write(file) == .free)
        #expect(other.hasExclusions)
        #expect((other.read(file) == .free) == (mode == .write))
        for path in [file, folder, w.project, file.uppercased()] {
            guard case .never = other.write(path) else { Issue.record("Could move or edit a reserved item"); continue }
        }
        #expect(other.write(w.project + "/Sources2") == .free)
        let disk = g.settings.forDisk
        #expect(disk.fromDisk == g.settings)
        #expect(mode == .write ? disk.guarded.contains { $0.path == folder } : disk.secret.contains(folder))
        #expect(Gate(folder: g.folder, person: g.person).settings == g.settings)
        g.remove(ann); g.update(ann)
        #expect(g.places(for: "Ann", stableID: id).hasExclusions)
    }

    @Test func missingIdentityCannotAdoptAReplacement() throws {
        let w = try World(), g = w.gate, id = try #require(g.agent("Ann")?.stableID)
        var s = g.settings
        s.assignments = [.init(path: w.project, agent: id, mode: .private)]
        let broken = Gate.Saved(settings: s.forDisk, team: g.team, shut: false)
        try JSONEncoder().encode(broken).write(to: URL(fileURLWithPath: g.folder + "/gate.json"))
        let loaded = Gate(folder: g.folder, person: g.person)
        #expect(loaded.shut && loaded.trouble != nil)
    }

    @Test func movedFolderAndReplacementStayShut() throws {
        let w = try World(), g = w.gate, id = try #require(g.agent("Ann")?.stableID)
        let old = w.project + "/Sources", new = w.project + "/Renamed"
        var s = g.settings
        s.assignments = [.init(path: old, agent: id, mode: .private)]
        g.change(s)
        try FileManager.default.moveItem(atPath: old, toPath: new)
        try FileManager.default.createDirectory(atPath: old, withIntermediateDirectories: false)
        let loaded = Gate(folder: g.folder, person: g.person)
        #expect(loaded.settings.suggestedMove(for: old, home: g.person) == new)
        #expect(loaded.settings.assignments == s.assignments)
        let p = loaded.places(for: "Ann", stableID: id)
        #expect(p.read(new + "/b.txt") != .free)
        #expect(p.write(old + "/file") != .free)
        #expect(p.write(w.project + "/other") == .free)
    }

    @Test func singleFilesAndPriority() throws {
        let w = try World(), g = w.gate, id = try #require(g.agent("Ann")?.stableID)
        let file = w.project + "/a.txt", other = w.project + "/Sources/b.txt"
        let wish = try Wish(["guarded": [.string(file)], "secret": [.string(other)]], .null, now: g.settings, team: g.team, home: g.person)
        var s = g.settings; wish.on(&s)
        s.assignments = [.init(path: w.project, agent: id, mode: .write)]
        g.change(s)
        let p = g.places(for: "Ann", stableID: id)
        #expect(p.read(file) == .free)
        #expect(p.write(file) == .ask("change your a.txt"))
        #expect(p.read(other) == .ask("open a private file"))
        #expect(p.write(other) != .free)
        #expect(p.write(file + ".extra") == .free)
        #expect(Places.line(file) == nil)
        let link = w.project + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        #expect(Places.line(link, allowFile: true) == nil)
        try FileManager.default.linkItem(atPath: file, toPath: w.project + "/alias")
        #expect(Places.line(file, allowFile: true) == nil)
        #expect(!wish.unchanged())
    }

    @Test func onlyAfterBothAndStillTheSameFolder() async throws {
        let both = try await BothTests(), g = both.g, folder = both.w.project + "/Sources"
        let request: JSON = ["assignments": [["agent": "Ann", "path": .string(folder), "mode": "private"]]]
        let pending = both.ask(request), mac = await both.w.waits()
        #expect(mac.full == "New: only Ann may read or change " + folder)
        g.answer(mac, .yes)
        let phone = await both.phone()
        #expect(g.settings.assignments == nil)
        try FileManager.default.moveItem(atPath: folder, toPath: folder + "2")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
        #expect(await g.hear(try both.face(phone.word)) == ["ok": true])
        await #expect(throws: Refusal.self) { try await pending.value }
        #expect(g.settings.assignments == nil)
        let next = both.ask(request), again = await both.w.waits()
        g.answer(again, .yes)
        let second = await both.phone()
        #expect(await g.hear(try both.face(second.word)) == ["ok": true])
        _ = try await next.value
        #expect(g.settings.assignments?.first?.agent == g.agent("Ann")?.stableID)
    }

    @Test func assignmentsMustBeUnambiguous() throws {
        let w = try World(), g = w.gate
        func row(_ path: String, _ agent: String = "Ann", _ mode: String = "write") -> JSON {
            ["path": .string(path), "agent": .string(agent), "mode": .string(mode)]
        }
        let folder = w.project, link = folder + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder + "/Sources")
        for rows in [[row(folder, "Missing")], [row(folder, "Ann", "read")], [row(folder), row(folder + "/Sources")],
                     [row(link)], [row(folder + "/a.txt")], [row(folder + "/[their name]")]] {
            #expect(throws: Refusal.self) { try Wish(["assignments": .array(rows)], .null, now: g.settings, team: g.team, home: g.person) }
        }
    }

    @Test func sandboxRespectsBothKinds() async throws {
        let w = try World(), g = w.gate, folder = w.project + "/Sources"
        for mode in [Settings.Assignment.Mode.write, .private] {
            var s = g.settings
            s.assignments = [.init(path: folder, agent: UUID(), mode: mode)]
            g.change(s)
            let p = g.places(for: "Ann"), job = Job(id: "test", agent: "Ann")
            let script = "cat Sources/b.txt; echo x > Sources/new; mv Sources Taken; echo ok > allowed"
            try job.start(["/usr/bin/sandbox-exec", "-p", Wall.profile(p, writable: [w.project], internet: false), "/bin/zsh", "-f", "-c", script], folder: w.project, env: ["PATH": "/bin"], seconds: 20) {}
            await until { job.state != .running }
            #expect(job.state == .done(0))
            #expect(job.output.contains("bee") == (mode == .write))
            #expect(w.has("work/App/allowed") && w.has("work/App/Sources/b.txt") && !w.has("work/App/Sources/new"))
        }
    }
}

extension FolderTests {
    @Test func panelPreservesIndependentRules() throws {
        let w = try World(), g = w.gate, home = g.person, id = try #require(g.agent("Ann")?.stableID)
        let path = w.project + "/Sources"
        var original = g.settings
        original.guarded.append(.init(path: path, label: "existing label"))
        original.secret.append(path)
        original.rememberFolders(home: home)
        let picked = try FileRule.pick(path, in: original, home: home)
        let reserved = try picked.applying(.reserve(id, .private), to: original, team: g.team, home: home)
        let row = try #require(FileRule.list(reserved, home: home).first { $0.kind == .reserved })
        #expect(try row.applying(.stop, to: reserved, team: g.team, home: home) == original)
        #expect(throws: Refusal.self) { try picked.applying(.reserve(id, .write), to: original, team: [], home: home) }
        try FileManager.default.moveItem(atPath: path, toPath: path + " moved")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        #expect(throws: Refusal.self) { try picked.applying(.reserve(id, .write), to: original, team: g.team, home: home) }
        let moved = try #require(FileRule.list(reserved, home: home).first { $0.kind == .reserved })
        let proposal = try moved.applying(.relocate, to: reserved, team: g.team, home: home)
        #expect(proposal.assignments?.first?.path == path + " moved")
        #expect(proposal.guarded == original.guarded && proposal.secret == original.secret)
    }

    @Test func panelChecksThePickedFileAgain() throws {
        let w = try World(), g = w.gate, path = w.project + "/a.txt", home = g.person
        let row = try FileRule.pick(path, in: g.settings, home: home)
        let saved = try row.applying(.protect(false), to: g.settings, team: g.team, home: home)
        #expect(saved.guarded.last?.path == path)
        let link = w.project + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
        #expect(throws: Refusal.self) { try FileRule.pick(link, in: g.settings, home: home) }
        try "replacement".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(throws: Refusal.self) { try row.applying(.protect(true), to: g.settings, team: g.team, home: home) }
    }
}
