import Foundation
import Testing
@testable import Bridge

@MainActor @Suite(.timeLimit(.minutes(1))) struct FileRequestTests {
    private func batch(_ w: World, _ name: String = "two.txt") -> JSON {
        ["folder": .string(w.root + "/outside"), "why": "The owner asked for these here.",
         "files": [["name": "One.txt", "text": "first"], ["name": .string(name), "text": "second"]]]
    }

    private func grant(_ w: World) async throws {
        w.gate.onAsk = { [weak g = w.gate] a in
            #expect(a.title.contains("one hour"))
            #expect(a.full.contains(w.root + "/outside"))
            guard case let .hour(folder, maker) = a.fileReview else { Issue.record("Missing hour review"); g?.answer(a, .no); return }
            #expect(folder == w.root + "/outside" && maker == w.maker.words)
            #expect(a.full.contains(maker) && a.full.contains("deletions"))
            g?.answer(a, .yes)
        }
        _ = try await w.call("fileHour", ["folder": .string(w.root + "/outside"), "why": "The owner asked."])
        w.gate.onAsk = { [weak g = w.gate] in g?.answer($0, .no) }
    }

    @Test func bothToolsRequireFilePower() async throws {
        let w = try World(powers: [])
        for tool in ["createFiles", "fileHour"] {
            #expect(Toolbox.all.contains { $0["name"].string == tool })
            #expect(Toolbox.outside.contains { $0["name"].string == tool })
            await #expect(throws: Refusal.self) { try await w.call(tool, batch(w)) }
        }
        #expect(w.gate.asks.isEmpty && w.gate.fileHours.isEmpty)
    }

    @Test func reviewKeepsWholeFilesSeparateFromAgentWords() async throws {
        let w = try World(), folder = w.root + "/outside"
        var reviewed = false
        let long = String(repeating: "a", count: 5000) + "\nFake.md\n\u{202E}end"
        w.gate.onAsk = { [weak g = w.gate] a in
            defer { g?.answer(a, .no) }
            guard case let .files(path, files) = a.fileReview else { Issue.record("Missing files"); return }
            reviewed = true
            #expect(path == folder && files.map(\.name) == ["First.md", "Last.md"])
            #expect(files.first?.contents == Plain.shown(long))
            #expect(files.last?.contents == "last")
            #expect(a.full.contains("⟨U+202E⟩end") && a.full.hasSuffix("Last.md\n+ last"))
            #expect(!a.full.contains("Agent reason") && a.why == "Agent reason")
        }
        let a: JSON = ["folder": .string(folder), "why": "Agent reason", "files": [
            ["name": "First.md", "text": .string(long)], ["name": "Last.md", "text": "last"]]]
        await #expect(throws: Refusal.self) { try await w.call("createFiles", a) }
        #expect(reviewed && !w.has("outside/First.md"))
    }

    @Test func guidanceUsesPersonalFolderAndWhyStillAsks() async throws {
        let w = try World()
        var settings = w.gate.settings
        settings.work.append("~/Desktop/{agent}")
        w.gate.change(settings)
        let path = JSON.string(w.root + "/outside/new.txt")
        w.gate.onAsk = { [weak g = w.gate] in Issue.record("Unexpected request"); g?.answer($0, .no) }
        do { _ = try await w.call("write", ["path": path, "text": "a"]); Issue.record("Created outside without asking") }
        catch { #expect("\(error)".contains("~/Desktop/Ann")) }
        w.gate.onAsk = { [weak g = w.gate] a in
            #expect(a.full.hasPrefix(w.root + "/outside/new.txt\n"))
            g?.answer(a, .yes)
        }
        _ = try await w.call("write", ["path": path, "text": "a", "why": "The owner asked for it here."])
        #expect(w.text("outside/new.txt") == "a")
        #expect(w.gate.fileHours.isEmpty)
    }

    @Test func oneYesForExactlyTheSubmittedFiles() async throws {
        let w = try World()
        var count = 0
        w.gate.onAsk = { [weak g = w.gate] a in
            count += 1
            #expect(a.full == "\(w.root)/outside/One.txt\n+ first\n\n\(w.root)/outside/two.txt\n+ second")
            g?.answer(a, .yes)
        }
        _ = try await w.call("createFiles", batch(w))
        #expect(count == 1 && w.text("outside/One.txt") == "first" && w.text("outside/two.txt") == "second")
        #expect(w.gate.fileHours.isEmpty)
    }

    @Test func noGrantFromDenialOrAnOutdatedYes() async throws {
        let w = try World(), g = w.gate
        let request: JSON = ["folder": .string(w.root + "/outside"), "why": "The owner asked."]
        g.onAsk = { [weak g] in g?.answer($0, .no) }
        await #expect(throws: Refusal.self) { try await w.call("fileHour", request) }
        await #expect(throws: Refusal.self) { try await w.call("createFiles", batch(w)) }
        g.onAsk = { [weak g] a in
            guard let g else { return }
            let old = g.settings
            var changed = old; changed.work.append(g.person + "/Other")
            g.change(changed); g.change(old)
            g.answer(a, .yes)
        }
        await #expect(throws: Refusal.self) { try await w.call("fileHour", request) }
        #expect(g.fileHours.isEmpty && !w.has("outside/One.txt"))
    }

    @Test func rejectsWholeListBeforeAsking() async throws {
        let w = try World()
        w.gate.onAsk = { [weak g = w.gate] in Issue.record("Unexpected request"); g?.answer($0, .no) }
        for name in ["o.txt", ".env", "ONE.TXT", "../escape", "sub/file", "a\nb", "key.pem", ""] {
            await #expect(throws: Refusal.self) { try await w.call("createFiles", batch(w, name)) }
        }
        #expect(!w.has("outside/One.txt"))
    }

    @Test(arguments: [true, false]) func changesDuringReviewStopTheList(replaceFolder: Bool) async throws {
        let w = try World(), dir = w.root + "/outside"
        w.gate.onAsk = { [weak g = w.gate] a in
            if replaceFolder {
                #expect(rename(dir, dir + "-old") == 0)
                #expect(mkdir(dir, 0o700) == 0)
            } else { #expect(link(dir + "/o.txt", dir + "/two.txt") == 0) }
            g?.answer(a, .yes)
        }
        await #expect(throws: Refusal.self) { try await w.call("createFiles", batch(w)) }
        #expect(!w.has("outside/One.txt") && !w.has("outside-old/One.txt"))
    }

    @Test func hourOnlyCoversOrdinaryFilesAndOneConnection() async throws {
        let w = try World(), dir = w.root + "/outside"
        let other = Maker(name: "Another", app: "Another", mark: "other", signed: true)
        w.gate.change("Ann/Agents") { $0.makers.append(other) }
        try grantSetup(w)
        try await grant(w)
        _ = try await w.call("createFiles", batch(w))
        _ = try await w.call("edit", ["path": .string(dir + "/o.txt"), "old": "out", "new": "in"])
        #expect(w.text("outside/o.txt") == "in\n")
        let args: JSON = ["path": .string(dir + "/new.txt"), "text": "content"]
        await #expect(throws: Refusal.self) { try await w.box.call("write", args, as: "Ann", from: other, ticket: "other") }
        for path in [dir + "/.env", dir + "/folder/deep", dir + "/guarded", dir + "/private", dir + "/own", w.root + "/alias/new", dir + "/../outside/new"] {
            await #expect(throws: Refusal.self) { try await w.call("write", ["path": .string(path), "text": "no"]) }
        }
        await #expect(throws: Refusal.self) { try await w.call("delete", ["paths": [.string(dir + "/o.txt")]]) }
        #expect(link(dir + "/o.txt", dir + "/linked") == 0)
        await #expect(throws: Refusal.self) { try await w.call("edit", ["path": .string(dir + "/linked"), "old": "in", "new": "no"]) }
        #expect(w.gate.trumps.isEmpty)
        _ = try await w.call("write", args)
        #expect(w.text("outside/new.txt") == "content")
    }

    private func grantSetup(_ w: World) throws {
        let dir = w.root + "/outside"
        #expect(symlink(dir, w.root + "/alias") == 0)
        var s = w.gate.settings
        s.guarded.append(.init(path: dir + "/guarded", label: "rules"))
        s.secret.append(dir + "/private")
        s.own = [dir + "/own"]
        w.gate.change(s)
    }

    @Test(arguments: 0..<8) func hourCannotSurvive(_ change: Int) async throws {
        let w = try World(), g = w.gate, a = try #require(g.agent("Ann"))
        try await grant(w)
        switch change {
        case 0: g.setResting(a, true); g.setResting(a, false)
        case 1: g.setShut(true); g.setShut(false)
        case 2: g.change(a.id) { $0.powers.remove(.apps) }
        case 3: g.change(a.id) { $0.name = "Renamed" }; g.change("Renamed/Agents") { $0.name = "Ann" }
        case 4: var s = g.settings; s.work.append(w.root + "/extra"); g.change(s)
        case 5: await w.clock.move(3600)
        case 6:
            var b = a; b.name = "Bo"; g.update(b); g.merge(b.id, into: a.id)
        default:
            #expect(rename(w.root + "/outside", w.root + "/previous") == 0)
            #expect(mkdir(w.root + "/outside", 0o700) == 0)
        }
        await #expect(throws: Refusal.self) { try await w.call("write", ["path": .string(w.root + "/outside/later"), "text": "no"]) }
        #expect(!w.has("outside/later") && g.fileHours.isEmpty)
    }
}
