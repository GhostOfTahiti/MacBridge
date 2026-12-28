import Foundation
import Testing
@testable import Bridge

/// The 1.1.5 writer drops fields it doesn't know. Don't use today's Agent or Settings for that step.
private struct Saved115: Codable {
    struct Options: Codable, Equatable {
        var owner: String, work: [String], guarded: [Settings.Guarded], secret: [String], own: [String]?
        var trash: String, oldTrash: String?, apart: [String]?, made: String?, address: String?, noSeeing: Bool?, noPressing: Bool?
    }
    struct Card: Codable, Equatable {
        var name: String, role: String, group: String, color: String, photo: String?
        var makers: [Maker], powers: Set<Power>, resting: Bool, apps: [String], also: [String]?, developer: [String]?
    }
    var settings: Options, team: [Card], shut: Bool, links: [Link]?, phones: [Phone]?
}

@MainActor @Suite(.timeLimit(.minutes(2))) struct TeamContinuity {
    @Test func upgradeRollbackUpgrade() throws {
        let w = try World(), folder = w.gate.folder, file = URL(fileURLWithPath: folder + "/gate.json")
        let photo = URL(fileURLWithPath: folder + "/Photos/example.png"), bytes = Data([1, 2, 3])
        try bytes.write(to: photo)
        w.gate.done("Example", "saved a draft")
        let link = Link(id: "example", app: "Cloud", host: "example.invalid")
        let phone = Phone(id: "device", name: "Handset", made: .now, passkey: Data([0]), place: nil)
        let settings = Saved115.Options(owner: "Owner", work: ["~/Work/{agent}"], guarded: [.init(path: "~/Rules", label: "rules")],
            secret: ["~/Private"], own: ["~/Source"], trash: "~/.Trash", oldTrash: "~/Bin", apart: ["a|b"], made: "1.1.0",
            address: "example.invalid", noSeeing: true, noPressing: false)
        var local = w.maker; local.last = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let card = Saved115.Card(name: "Example", role: "Editor", group: "Developers", color: "#fff", photo: "example.png",
            makers: [local, link.maker], powers: [.files], resting: true, apps: ["test.app"], also: ["Earlier"], developer: [local.mark])
        let old = Saved115(settings: settings, team: [card], shut: true, links: [link], phones: [phone])
        try JSONEncoder().encode(old).write(to: file)
        func open() -> Gate { Gate(folder: folder, person: w.gate.person) }
        func rollback() throws -> Saved115 { try JSONDecoder().decode(Saved115.self, from: Data(contentsOf: file)) }
        let g = open(), a = try #require(g.team.first), id = try #require(a.stableID)
        #expect(g.shut && g.trouble == nil && a.resting)
        #expect(a.isDeveloper(from: local) && !a.isDeveloper(from: link.maker))
        #expect(g.known("Earlier", link.maker) == a.name)
        #expect(a.title == "Editor" && a.platform == "Test, Cloud")
        #expect(open().team.first?.stableID == id)
        let back = try rollback()
        #expect(back.settings == settings && back.team == [card] && back.shut)
        #expect(back.links == [link] && back.phones == [phone])
        g.change(a.id) { $0.title = "Reviewer" }
        g.remove(link); g.remove(phone)
        var older = try rollback()
        #expect(older.team[0].role == "Reviewer" && older.team[0].makers == [local])
        #expect(older.links == [] && older.phones == [])
        older.team[0].developer = nil
        try JSONEncoder().encode(older).write(to: file)
        let again = open(), next = try #require(again.team.first)
        #expect(again.shut && again.trouble == nil && next.resting && !next.isDeveloper)
        #expect(next.stableID != nil && next.stableID != id && open().team == again.team)
        #expect(again.links.isEmpty && again.phones.isEmpty && again.known("Earlier", link.maker) == "Earlier")
        #expect(try rollback().team == older.team && rollback().settings == settings)
        #expect(again.deeds.map(\.what) == ["saved a draft"])
        #expect(next.photo == "example.png")
        #expect(try Data(contentsOf: photo) == bytes)
    }

    @Test func identityBelongsToOneCard() throws {
        let w = try World(), g = w.gate, first = try #require(g.team.first)
        let id = g.change(first.id) { $0.name = "Renamed"; $0.group = "New"; $0.stableID = UUID() }
        #expect(g.team.first?.stableID == first.stableID)
        let file = URL(fileURLWithPath: g.folder + "/gate.json")
        var saved = try JSONDecoder().decode(Gate.Saved.self, from: Data(contentsOf: file))
        #expect(saved.team.first?.id == id && saved.team.first?.stableID == first.stableID)
        saved.team.append(first)
        try JSONEncoder().encode(saved).write(to: file)
        let closed = Gate(folder: g.folder, person: g.person)
        #expect(closed.shut && closed.team.isEmpty && closed.trouble != nil)
    }

    @Test func suggestionsAndConsent() async throws {
        let g = Gate(folder: ""), cloud = Link(app: "Cloud", host: "example.invalid").maker
        var a = Agent(name: "Oak", role: "Writer", group: "Agents", color: "#fff")
        a.makers = [cloud]; a.also = ["First"]; a.powers = [.files]
        var b = Agent(name: "Oaken", role: "Editor", group: "Developers", color: "#fff")
        b.makers = [cloud]; g.update(a); g.update(b)
        #expect(g.twins == nil)
        let into = g.change(b.id) { $0.name = "Oak Studio" }
        #expect(g.twins == nil)
        let pair = try #require(g.similarCards)
        g.keepApart(pair)
        #expect(g.similarCards == nil && g.team.count == 2)
        let local = Maker(name: "Example", app: "Local", mark: "local", signed: true)
        g.change(into) { $0.makers = [local]; $0.developer = [local.mark] }
        let before = g.team
        g.onAsk = { [unowned g] in g.answer($0, .no) }
        #expect(await !g.requestMerge(a.id, into: into))
        #expect(g.team == before)
        g.onAsk = { [unowned g] ask in
            let copy = g.team[0]; g.remove(copy); g.update(copy); g.answer(ask, .yes)
        }
        #expect(await !g.requestMerge(a.id, into: into))
        #expect(g.team.count == 2 && g.agent(a.name)?.stableID != before[0].stableID)
        g.allow("Oak Studio", "temporary", always: false)
        g.onAsk = { [unowned g] in g.answer($0, .yes) }
        #expect(await g.requestMerge(a.id, into: into))
        #expect(!g.recent("Oak Studio temporary"))
        let kept = try #require(g.team.first)
        #expect(g.team.count == 1 && kept.stableID == before[1].stableID)
        #expect(kept.title == "Editor" && kept.otherTitles == ["Writer"])
        #expect(kept.makers == [local, cloud] && kept.isDeveloper(from: local) && !kept.isDeveloper(from: cloud))
        #expect(g.known("First", cloud) == kept.name && g.known(a.name, cloud) == kept.name)
    }

    @Test func mergingNeverWidensSwitches() async throws {
        try await forAll(100) { d, _ in
            let g = Gate(folder: "")
            for name in ["A", "B"] {
                var a = Agent(name: name, role: "", group: "Developers", color: "")
                a.powers = Set(Power.allCases.filter { _ in d.chance(2) })
                a.apps = ["one", "two"].filter { _ in d.chance(2) }; a.resting = d.chance(2)
                a.makers = [Maker(name: "Test", app: "Local", mark: "same", signed: true)]
                if d.chance(2) { a.developer = ["same"] }
                g.update(a)
            }
            let before = g.team
            g.merge(before[0].id, into: before[1].id)
            let kept = g.team[0]
            for a in before {
                if !kept.powers.isSubset(of: a.powers) || !Set(kept.apps).isSubset(of: a.apps) ||
                    a.resting && !kept.resting || kept.isDeveloper && !a.isDeveloper { return "a merge gave a connection more" }
            }
            return nil
        }
    }
}

extension BothTests {
    @Test(arguments: 0..<4) func workshopMerge(_ scenario: Int) async throws {
        var a = Agent(name: "Oak", role: "Editor", group: "Team", color: "#fff")
        var b = Agent(name: "Pine", role: "Writer", group: "Team", color: "#fff")
        let web = Link(app: "Cloud", host: "example.invalid").maker
        a.also = ["Acorn"]; a.makers = [web]; a.powers = [.files]; a.apps = ["test.app"]
        b.also = ["Cone"]; b.makers = [w.maker]; b.apps = ["test.app", "other.app"]
        g.update(a); g.update(b)
        let old = g.team, task = ask(.null, ["Oak": ["mergeInto": "Pine"]])
        let mac = await w.waits()
        #expect(mac.here && mac.full.contains("Merge Oak into Pine.") && mac.full.contains("Powers: Files."))
        g.answer(mac, .yes)
        let second = await phone()
        #expect(second.there && second.full == mac.full && g.team == old)
        switch scenario {
        case 1: g.answer(second, .no)
        case 2: g.remove(old[2]); g.update(old[2])
        case 3: g.change(a.id) { $0.makers.removeAll() }
        default: break
        }
        if scenario != 1 { #expect(await g.hear(try face(second.word)) == ["ok": true]) }
        if scenario != 0 {
            await #expect(throws: Refusal.self) { try await task.value }
            #expect(g.team.count == old.count && g.agent("Oak")?.name == "Oak")
            if scenario != 1 { #expect(!g.merge(old[1], into: old[2])) }
            return
        }
        #expect(try await task.value.contains("Merge Oak into Pine."))
        let kept = try #require(g.agent("Pine"))
        #expect(kept.makers == [w.maker, web] && kept.apps == ["test.app"] && kept.powers == [.files])
        #expect(g.known("Acorn", web) == "Pine" && g.known("Cone", w.maker) == "Pine" && g.known("Oak", web) == "Pine")
    }

    @Test func workshopMergeMustStandAlone() throws {
        let b = Agent(name: "Pine", role: "", group: "Team", color: "#fff")
        g.update(b)
        let before = g.team, cards: JSON = ["Ann": ["mergeInto": "Pine"]]
        func check(_ settings: JSON, _ cards: JSON) throws {
            _ = try Wish(settings, cards, now: g.settings, team: g.team, home: g.person)
        }
        #expect(throws: Refusal.self) { try check(["seeing": true], cards) }
        #expect(throws: Refusal.self) { try check(.null, ["Ann": ["mergeInto": "Pine", "paused": false]]) }
        #expect(throws: Refusal.self) { try check(.null, ["Ann": ["mergeInto": "Ann"]]) }
        for card in before {
            var s = g.settings
            s.assignments = [.init(path: w.project, agent: try #require(card.stableID), mode: .private)]
            g.change(s)
            #expect(throws: Refusal.self) { try check(.null, cards) }
            g.merge(ann, into: b.id)
            #expect(g.team == before)
        }
    }
}
