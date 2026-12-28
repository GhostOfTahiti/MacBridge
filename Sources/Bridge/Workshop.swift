import Foundation

/// For agents that work on MacBridge itself. The owner puts them in the group Developers and says yes once with Touch ID, or hands one the trump card for an hour.
/// It shows what MacBridge is doing, and never a key. `change` is the only thing here that can let an agent do more, and it takes the owner's finger and face (Change.swift).
extension Toolbox {
    func workshop(_ a: JSON, _ c: Caller, _ maker: Maker) async throws -> [Content] {
        try await c.gate.enter(c.me, maker, c)
        let say: String
        switch a["what"].string ?? "" {
        case "status": say = await gate.status()
        case "history": say = try await gate.history(a["day"].string)
        case "crashes": say = Workshop.crashes(c.places.home)
        case "own":
            let folders = a["paths"].strings.map(c.places.full)
            guard !folders.isEmpty, folders.allSatisfy({ Files.isFolder($0) && $0.hasPrefix(c.places.home + "/") }) else { throw Refusal("Give the folders with MacBridge's code and builds. They have to exist, inside the home folder.") }
            // Folders are only ever added, so this can close more but never open anything.
            let was = await gate.settings.own ?? [], all = was + folders.map(c.places.short).filter { !was.contains($0) }
            let yes = await gate.ask(c.name, title: "keep MacBridge's own folders for developers", quote: all.joined(separator: ", "), note: "No other agent can open or change them", why: c.why, full: all.joined(separator: "\n"), here: true)
            guard yes == .yes else { throw Refusal(await gate.refused(yes)) }
            try await c.commit { var s = gate.settings; s.own = all; gate.change(s) }
            await gate.done(c.name, "kept MacBridge's folders for developers", all.joined(separator: "\n"))
            return [.text("Only developers can go there now: \(all.joined(separator: ", "))")]
        case "change": return [.text(try await change(a, c))]
        default: throw Refusal("`what` is status, history, crashes, own or change.")
        }
        await gate.done(c.name, "checked how MacBridge is doing")
        return [.text(say)]
    }
}

enum Workshop {
    /// macOS writes these when an app stops by itself. The newest one comes with its first part, which says where it went wrong.
    static func crashes(_ home: String) -> String {
        let folder = home + "/Library/Logs/DiagnosticReports", all = Files.names(folder).filter { $0.hasPrefix("MacBridge") }.sorted { (Files.version(folder + "/" + $0)?.written ?? 0) > (Files.version(folder + "/" + $1)?.written ?? 0) }
        guard let newest = all.first else { return "No crash reports." }
        let text = String(decoding: FileManager.default.contents(atPath: folder + "/" + newest) ?? Data(), as: UTF8.self)
        return all.prefix(10).joined(separator: "\n") + "\n\n=== \(newest)\n" + text.prefix(12_000)
    }
}

extension Gate {
    /// A developer from its own app, or whoever holds the trump card right now.
    func isDeveloper(_ me: Agent, from m: Maker) -> Bool { me.isDeveloper(from: m) || trumpLeft(me.id) != nil }
    /// Lets a developer in. The group comes from the owner and the yes from a finger on this Mac, never from a phone.
    func enter(_ me: Agent, _ maker: Maker, _ c: Toolbox.Caller) async throws {
        if isDeveloper(me, from: maker) { return }
        guard me.saysDeveloper else { throw Refusal("Only MacBridge's developers can use this. \(settings.owner) decides who that is: the group Developers in Your team, or the trump card on \(me.name)'s card.") }
        let yes = await ask(me.name, title: "work on MacBridge itself", quote: "It's in your group \(Plain.clean(me.group)), and comes in through \(maker.app)", note: "It can change MacBridge's code, and see its settings and history.", why: c.why, same: "developer \(me.id) \(maker.mark)", here: true)
        guard yes == .yes else { throw Refusal(refused(yes)) }
        _ = try c.gate.commit(c.name, c.stamp) { change(me.id) { $0.developer = ($0.developer ?? []) + [maker.mark] } }
    }
    /// Remembers why something didn't work, so a developer can find out later.
    func failed(_ agent: String, _ tool: String, _ e: Error) {
        trail.append("\(Keep.stamp("%H:%M:%S")) \(Plain.clean(agent, 24)) \(Plain.clean(tool, 12)): \(Plain.clean((e as? Refusal)?.description ?? e.localizedDescription, 160))")
        trail.removeFirst(max(0, trail.count - 60))
    }
    func status() -> String {
        func list(_ p: [String]) -> String { p.isEmpty ? "none" : p.joined(separator: ", ") }
        let s = settings, off = Set(Power.allCases)
        let assignments = (s.assignments ?? []).map { rule in
            let name = team.first { $0.stableID == rule.agent }?.name ?? "removed agent"
            return "\(rule.path) (\(name), \(rule.mode.rawValue))"
        }
        let paths = s.work + s.guarded.map(\.path) + s.secret + (s.own ?? []) + (s.assignments ?? []).map(\.path)
        let moves = paths.compactMap { path in s.suggestedMove(for: path, home: person).map { "\(path) → \($0)" } }
        let possible = similarCards.map { "\($0.from.name) and \($0.into.name) via \($0.app)" } ?? "none"
        let people = team.map { a in
            "- \(a.name), \(a.role), in \(a.group)" + (a.isDeveloper ? ", developer" : trumpLeft(a.id) != nil ? ", holds the trump card" : "") + (a.resting ? ", paused" : "") + ". " + (a.makers.isEmpty ? "No way in yet" : "Through " + a.makers.map(\.words).joined(separator: " and "))
                + (off.subtracting(a.powers).isEmpty ? "" : ". Off: " + off.subtracting(a.powers).map(\.rawValue).sorted().joined(separator: ", ")) + (a.apps.isEmpty ? "" : ". Apps: " + a.apps.joined(separator: ", "))
        }
        return """
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Gate: \(shut ? "shut" : "open")\(trouble.map { ". " + $0 } ?? "")\(away ? ", owner away" : "")
        Work folders: \(list(s.work))
        Asks every time: \(list(s.guarded.map(\.path)))
        Private: \(list(s.secret))
        Assigned folders: \(list(assignments))
        Moved, waiting for your approval: \(list(moves))
        Only for developers: \(list(s.own ?? []))
        Trash: \(s.trash)
        Seeing apps: \(s.noSeeing == true ? "off" : "on"). Using apps: \(s.noPressing == true ? "off" : "on")
        Internet: \(s.address == nil ? "no address" : reached ? "address answers" : "address doesn't answer"). Connected: \(list(links.map(\.app))). Phones: \(phones.count)
        Waiting for a yes: \(asks.count). Commands running: \(jobs.count)

        Team
        \(people.joined(separator: "\n"))
        Possible duplicate: \(possible)

        Refused or failed since MacBridge opened
        \(trail.isEmpty ? "nothing" : trail.joined(separator: "\n"))
        """
    }
}
