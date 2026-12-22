import Bridge
import Foundation

/// `MacBridge demo fresh|gate|ask|long|reading|waiting|menu|team|history|setup|shut`: made-up agents in a throwaway folder, for pictures and for trying the look.
@MainActor enum Demo {
    static func gate(_ page: String) -> Gate {
        let g = Gate(folder: NSTemporaryDirectory() + "MacBridge-demo-\(ProcessInfo.processInfo.processIdentifier)")
        if page.hasPrefix("fresh") { return g }
        let maker = Maker(name: "Example", app: "Example", mark: "demo", signed: true)
        let team: [(String, String, String, Bool)] = [("Ada", "Research", "Team", true), ("Kepler", "Codex", "Team", true), ("Juno", "Claude Code", "Team", true), ("Marlow", "Mail and calendar", "Team", false), ("Iris", "Design", "Team", false), ("Otto", "Money", "Home", false), ("Wren", "Travel", "Home", false)]
        for (i, t) in team.enumerated() { var a = Agent(name: t.0, role: t.1, group: t.2, color: Gate.colors[i]); if t.3 { a.makers = [maker] }; g.update(a) }
        // Someone's own team can stand in for the made-up one, to take their own pictures.
        if let real = ProcessInfo.processInfo.environment["MACBRIDGE_DEMO_TEAM"], let d = FileManager.default.contents(atPath: real), let mine = try? JSONDecoder().decode([Agent].self, from: d) {
            team.indices.forEach { i in g.team.first { $0.name == team[i].0 }.map(g.remove) }
            mine.forEach(g.update)
            for a in mine { if let p = a.photo { try? FileManager.default.copyItem(atPath: (real as NSString).deletingLastPathComponent + "/Photos/" + p, toPath: g.folder + "/Photos/" + p) } }
        }
        return g
    }
    static func play(_ page: String, _ g: Gate, _ desk: Desk) {
        if page.hasPrefix("fresh") { desk.page = page == "fresh-team" ? .team : page == "fresh-setup" ? .setup : .gate; return }     // what a new owner sees
        let names = g.team.filter { !$0.makers.isEmpty }.map(\.name)
        g.pretend(names)
        switch page {
        case "team":
            desk.page = .team
            if let d = ProcessInfo.processInfo.environment["PHOTOS"] { print(Photos.add(((try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: d), includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }, g)) }
        case "history": desk.page = .history; g.pretendAsk(names[0], away: true); g.pretendAsk(names[min(2, names.count - 1)], second: true, away: true)
        case "setup": desk.page = .setup; g.pretendOutside()
        case "shut": g.setShut(true)
        case "picked": desk.picked = names[0]
        case "ask", "asking", "menu": g.pretendAsk(names[0])
        case "long", "reading": g.pretendAsk(names[min(1, names.count - 1)], long: true)
        case "waiting": desk.page = .history; g.pretendAsk(names[min(1, names.count - 1)], long: true, away: true); g.pretendAsk(names[min(2, names.count - 1)], second: true, away: true)
        default: break
        }
        guard page == "gate" else { return }
        Task { var i = 0; while true { try? await Task.sleep(for: .seconds(2.4)); g.pretendDeed(names[i % names.count]); i += 1 } }
    }
}
