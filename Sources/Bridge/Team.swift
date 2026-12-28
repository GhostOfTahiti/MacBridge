import Foundation

/// What the owner does with the cards in Your team: their order, two cards for the same agent, old ways in, and the trump card.
extension Gate {
    // MARK: Order

    /// The groups, in the owner's order.
    public var groups: [String] { team.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }
    /// Puts an agent in a group, in front of another one or at the end.
    public func place(_ id: Agent.ID, in group: String, before: Agent.ID? = nil) {
        guard id != before, team.contains(where: { $0.id == id }) else { return }
        let now = change(id) { $0.group = group }
        guard let i = team.firstIndex(where: { $0.id == now }), team[i].group == group else { return }
        let a = team.remove(at: i)
        team.insert(a, at: before.flatMap { b in team.firstIndex { $0.id == b } } ?? team.lastIndex { $0.group == group }.map { $0 + 1 } ?? min(i, team.count)); save()
    }
    /// Moves a whole group in front of another one, or to the end.
    public func placeGroup(_ name: String, before: String? = nil) {
        guard name != before else { return }
        var order = groups.filter { $0 != name }
        order.insert(name, at: before.flatMap(order.firstIndex) ?? order.count)
        team = order.flatMap { g in team.filter { $0.group == g } }; save()
    }

    // MARK: The same agent twice

    /// A suggestion only. Sharing an internet connection alone says nothing about identity.
    public struct Twins: Equatable, Sendable { public let from: Agent, into: Agent; public let app: String; var key: String { [from.name, into.name].map { $0.lowercased() }.sorted().joined(separator: "|") } }
    public var twins: Twins? { match(similarNames: false) }
    var similarCards: Twins? { match(similarNames: true) }
    private func match(similarNames: Bool) -> Twins? {
        func longer(_ name: String, than short: String) -> Bool {
            let words = { (s: String) in s.split { !$0.isLetter && !$0.isNumber }.map { Places.fold(String($0)) } }
            let a = words(name), b = words(short)
            return !b.isEmpty && a.count > b.count && (a.starts(with: b) || a.suffix(b.count).elementsEqual(b))
        }
        for (i, a) in team.enumerated() { for b in team.dropFirst(i + 1) where !a.isCalled(b.name) {
            let related = similarNames && (longer(a.name, than: b.name) || longer(b.name, than: a.name))
            guard let m = a.makers.first(where: { m in
                b.makers.contains { $0.app == m.app && ($0.mark == m.mark || related) }
                    && (!m.isWeb || related || a.isCalled(m.app) || b.isCalled(m.app))
            }) else { continue }
            let worth = { (x: Agent) in (x.isCalled(m.app) ? 0 : 4) + (x.photo == nil ? 0 : 2) + (x.saysDeveloper ? 1 : 0) }, d = worth(b) > worth(a) ? Twins(from: a, into: b, app: m.app) : Twins(from: b, into: a, app: m.app)
            if settings.apart?.contains(d.key) != true, Merge(a, b, settings: settings) != nil { return d }
        } }
        return nil
    }
    public func keepApart(_ d: Twins) { var s = settings; s.apart = (s.apart ?? []) + [d.key]; change(s) }
    struct Merge: Sendable {
        let from: Agent, into: Agent
        init?(_ a: Agent, _ b: Agent, settings: Settings) {
            guard a.id != b.id, let first = a.stableID, let second = b.stableID, first != second,
                  !(settings.assignments ?? []).contains(where: { $0.agent == first || $0.agent == second }) else { return nil }
            from = a; into = b
        }
        var summary: String {
            let powers = from.powers.intersection(into.powers).map(\.rawValue).sorted()
            let apps = into.apps.filter(from.apps.contains)
            return ["Merge \(from.name) into \(into.name). All connections and earlier names will use \(into.name)’s folders.",
                    "Keep \(into.name) \(from.resting || into.resting ? "paused" : "active"). End temporary access.",
                    "Powers: \(powers.isEmpty ? "none" : powers.joined(separator: ", ")).",
                    "Allowed apps: \(apps.isEmpty ? "none" : apps.joined(separator: ", "))."].joined(separator: "\n")
        }
    }
    /// For any two cards, including ones we wouldn't suggest. Never apply a yes to a replacement card.
    @discardableResult public func requestMerge(_ from: Agent.ID, into: Agent.ID) async -> Bool {
        let before = settings
        guard let a = team.first(where: { $0.id == from }), let b = team.first(where: { $0.id == into }),
              let plan = Merge(a, b, settings: before) else { return false }
        guard await ask("MacBridge", title: "merge \(a.name) into \(b.name)", quote: a.makers.map(\.words).joined(separator: ", "),
                        note: "These connections will use \(b.name)’s folders. Only switches on for both stay on.", why: "", full: plan.summary, here: true) == .yes,
              settings == before else { return false }
        return merge(a, into: b)
    }
    /// Called only after Desk.loosen or requestMerge. Never carry a temporary grant across a merge.
    public func merge(_ from: Agent.ID, into: Agent.ID) {
        guard let a = team.first(where: { $0.id == from }), let b = team.first(where: { $0.id == into }) else { return }
        merge(a, into: b)
    }
    /// Use the actual cards shown for approval. A replacement can have the same name and group.
    @discardableResult public func merge(_ a: Agent, into b: Agent) -> Bool {
        // Maker equality ignores last use. Carry forward connections used while approval was pending.
        guard let source = team.first(where: { $0.id == a.id }), source == a, team.first(where: { $0.id == b.id }) == b,
              Merge(a, b, settings: settings) != nil, (try? combineWebsites(a, into: b)) != nil else { return false }
        detach(a, mergingInto: b); endTrump(b.id); takeBack(b.name)
        for job in jobs.values where job.agent == b.name { job.stop("The cards were merged. Start the command again.") }
        change(b.id) { x in
            x.powers.formIntersection(a.powers); x.apps.removeAll { !a.apps.contains($0) }
            x.resting = x.resting || a.resting
            for m in source.makers {
                if let i = x.makers.firstIndex(where: { $0.mark == m.mark }) {
                    if let last = m.last, last > (x.makers[i].last ?? .distantPast) { x.makers[i].last = last }
                    if !a.isDeveloper(from: m) { x.developer?.removeAll { $0 == m.mark } }
                } else {
                    x.makers.append(m)
                    if x.saysDeveloper && a.isDeveloper(from: m) { x.developer = (x.developer ?? []) + [m.mark] }
                }
            }
            for name in [a.name] + (a.also ?? []) where !x.isCalled(name) && !x.wasCalled(name) { x.also = (x.also ?? []) + [name] }
            for title in [a.title] + (a.otherTitles ?? []) where !title.isEmpty && title != x.title {
                if x.title.isEmpty { x.title = title }
                else if x.otherTitles?.contains(title) != true { x.otherTitles = (x.otherTitles ?? []) + [title] }
            }
            if x.photo == nil { x.photo = a.photo }
        }
        return true
    }

    // MARK: Ways in that nobody uses

    /// Takes back every way in that nobody came through for 30 days. Coming back needs one Touch ID, like the first time.
    public func forgetOldWays() {
        let now = time.now()
        for a in team {
            let old = a.makers.filter { ($0.last ?? now) < now.addingTimeInterval(-30 * 86_400) }
            if a.makers.contains(where: { $0.last == nil }) { change(a.id) { x in for i in x.makers.indices where x.makers[i].last == nil { x.makers[i].last = now } } }      // from before 1.1.0: the 30 days start today
            guard !old.isEmpty else { continue }
            change(a.id) { x in x.makers.removeAll { m in old.contains { $0.mark == m.mark } } }
            done("MacBridge", "took back a way in that nobody used for 30 days", "\(a.name): \(old.map(\.words).joined(separator: ", "))")
        }
    }

    // MARK: The trump card

    public nonisolated static let trumpMinutes = 60.0
    public struct Held: Sendable, Equatable { public let name: String, until: Date }
    /// How long an agent still holds it, in seconds, or nil.
    public func trumpLeft(_ id: Agent.ID) -> Double? { trumps[id].map { $0.until.timeIntervalSince(time.now()) }.flatMap { $0 > 0 ? $0 : nil } }
    /// The second half of giving it. The app has asked for a finger on this Mac already, and now the phone asks for the owner's face. Only then does it count.
    /// For one hour the agent may go into MacBridge's own folders, like a developer. Nothing else changes: what always asks still asks.
    public func giveTrump(_ id: Agent.ID, minutes: Double = Gate.trumpMinutes) async -> String? {
        guard let a = team.first(where: { $0.id == id }) else { return "That agent isn't here any more." }
        guard !shut else { return "Open the gate first." }
        if let noFace { return noFace }
        let what = "It gets into MacBridge's own folders, like a developer."
        let said = await face(a.name, title: "hold your trump card for an hour", quote: what, note: "You just gave it on your Mac. It ends by itself.", why: "", full: what)
        guard said == .yes, !shut, let now = team.first(where: { $0.id == id }), !now.resting else { return said == .late ? "Your phone didn't answer in time." : said == .no ? "You said no on your phone." : "It was cancelled." }
        let held = Held(name: a.name, until: time.now().addingTimeInterval(minutes * 60))
        trumps[id] = held; done(a.name, "got your trump card", "For \(Int(minutes)) minutes. You said yes with Touch ID and with Face ID.")
        Task { await time.wait(minutes * 60); if self.trumps[id] == held { self.endTrump(id) } }
        return nil
    }
    /// Over at once, also for a command that still runs.
    public func endTrump(_ id: Agent.ID) {
        guard let held = trumps.removeValue(forKey: id) else { return }
        takeBack(held.name)
        for j in jobs.values where Places.fold(j.agent) == Places.fold(held.name) { j.stop("The trump card is over.") }
    }
}
