import AppKit
import Bridge

/// `MacBridge demo <page>`: made-up agents in a throwaway folder, for pictures and for trying the look.
/// Pages: fresh fresh-team fresh-setup gate picked asking reading told shut touch ask plain long menu team double card new drag history waiting day search setup setup-end moved
@MainActor enum Demo {
    static func isPopup(_ page: String) -> Bool { ["ask", "plain", "long"].contains(page) }
    static func gate(_ page: String) -> Gate {
        let g = Gate(folder: NSTemporaryDirectory() + "MacBridge-demo-\(ProcessInfo.processInfo.processIdentifier)")
        if page.hasPrefix("fresh") { return g }
        let app = Maker(name: "Example", app: "Claude", mark: "demo", signed: true), other = Maker(name: "Example", app: "Codex", mark: "demo2", signed: true)
        let team: [(String, String, String, Maker?)] = [("Ada", "Claude", "Developers", app), ("Kepler", "Codex", "Developers", other), ("Juno", "ChatGPT", "Team", Maker(name: "Example", app: "ChatGPT", mark: "demo3", signed: true)), ("Marlow", "Mail and calendar", "Team", nil), ("Iris", "Design", "Team", nil), ("Otto", "Money", "Home", nil), ("Wren", "Travel", "Home", nil)]
        for (i, t) in team.enumerated() { var a = Agent(name: t.0, role: t.1, group: t.2, color: Gate.colors[i]); if var m = t.3 { m.last = .now; a.makers = [m] }; g.update(a) }
        // Someone's own team can stand in for the made-up one, to take their own pictures.
        if let real = ProcessInfo.processInfo.environment["MACBRIDGE_DEMO_TEAM"], let d = FileManager.default.contents(atPath: real), let mine = try? JSONDecoder().decode([Agent].self, from: d) {
            team.indices.forEach { i in g.team.first { $0.name == team[i].0 }.map(g.remove) }
            mine.forEach(g.update)
            for a in mine { if let p = a.photo { try? FileManager.default.copyItem(atPath: (real as NSString).deletingLastPathComponent + "/Photos/" + p, toPath: g.folder + "/Photos/" + p) } }
        }
        if page == "double" { var a = Agent(name: "Claude", role: "Claude", group: "Agents", color: "#C8B48A"); a.makers = g.team[0].makers; g.update(a) }
        return g
    }
    static func play(_ page: String, _ g: Gate, _ desk: Desk) {
        if page.hasPrefix("fresh") { desk.page = page == "fresh-team" ? .team : page == "fresh-setup" ? .setup : .gate; return }     // what a new owner sees
        let names = g.team.filter { !$0.makers.isEmpty }.map(\.name)
        g.pretend(names)
        switch page {
        case "team", "double", "drag":
            desk.page = .team
            if let d = ProcessInfo.processInfo.environment["PHOTOS"] { print(Photos.add(((try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: d), includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }, g)) }
        case "card": desk.page = .team; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { let who = ProcessInfo.processInfo.environment["CARD"]; desk.card = g.team.first { $0.name == who } ?? g.team[min(2, g.team.count - 1)] }
        case "new": desk.page = .team; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { desk.card = Agent(name: "", role: "", group: "Team", color: Gate.colors[5]) }
        case "history": desk.page = .history; g.pretendAsk(names[0], away: true); g.pretendAsk(names[min(2, names.count - 1)], second: true, away: true)
        case "day", "search": desk.page = .history; desk.words = page == "day" ? "" : "lighthouse"
        case "setup", "setup-end", "moved": desk.page = .setup; g.pretendOutside(); if page == "moved" { g.pretendMoved(); desk.aside = "Codex" }
        case "shut": g.setShut(true)
        case "touch": g.setShut(true); Task { try? await Task.sleep(for: .seconds(0.8)); await desk.setShut(false) }
        case "picked": desk.picked = names[0]
        case "ask", "asking": g.pretendAsk(names[0])
        case "menu": g.pretendOutside(); g.pretendAsk(names[0])
        case "plain": g.pretendAsk(names[0], plain: true)
        case "told": g.pretendAsk(names[0], plain: true)
        case "long", "reading": g.pretendAsk(names[min(1, names.count - 1)], long: true)
        case "waiting": desk.page = .history; g.pretendAsk(names[min(1, names.count - 1)], long: true, away: true); g.pretendAsk(names[min(2, names.count - 1)], second: true, away: true)
        default: break
        }
        guard page == "gate" else { return }
        Task { var i = 0; while true { try? await Task.sleep(for: .seconds(2.4)); g.pretendDeed(names[i % names.count]); i += 1 } }
    }

    /// Uses the window by itself, with the same clicks a hand would make. Places are counted from the top left.
    static func act(_ page: String, _ w: NSWindow) {
        switch page {
        case "drag": Task { try? await Task.sleep(for: .seconds(1.2)); await hand(w, from: CGPoint(x: 280, y: 200), to: CGPoint(x: 640, y: 470), letGo: ProcessInfo.processInfo.environment["LET_GO"] != nil) }
        case "setup-end": Task { try? await Task.sleep(for: .seconds(1)); scrollers(w.contentView).forEach { s in s.documentView.map { d in d.scroll(NSPoint(x: 0, y: d.isFlipped ? d.bounds.height : 0)) } } }
        default: break
        }
    }
    private static func scrollers(_ v: NSView?) -> [NSScrollView] { guard let v else { return [] }; return (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap { scrollers($0) } }
    private static func hand(_ w: NSWindow, from a: CGPoint, to b: CGPoint, letGo: Bool) async {
        func send(_ t: NSEvent.EventType, _ p: CGPoint) {
            NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: (w.contentView?.bounds.height ?? 760) - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseUp ? 0 : 1).map { NSApp.postEvent($0, atStart: false) }
        }
        send(.leftMouseDown, a)
        for i in 1...30 { try? await Task.sleep(for: .milliseconds(25)); let q = Double(i) / 30; send(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * q, y: a.y + (b.y - a.y) * q)) }
        if letGo { try? await Task.sleep(for: .milliseconds(200)); send(.leftMouseUp, b) }
    }
}
