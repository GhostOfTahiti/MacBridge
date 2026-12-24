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

    /// Two cards that come in through the same app on this Mac, so they may be one agent. `into` is the one that would stay.
    public struct Twins: Equatable, Sendable { public let from: Agent, into: Agent; public let app: String; var key: String { [from.name, into.name].map { $0.lowercased() }.sorted().joined(separator: "|") } }
    public var twins: Twins? {
        for (i, a) in team.enumerated() { for b in team.dropFirst(i + 1) where !a.isCalled(b.name) {
            // Many agents may share a connection from the internet. There it only looks like one agent when a card has the app's own name.
            guard let m = a.makers.first(where: { m in b.makers.contains { $0.mark == m.mark && $0.app == m.app } && (!m.isWeb || [a, b].contains { $0.isCalled(m.app) }) }) else { continue }
            let worth = { (x: Agent) in (x.isCalled(m.app) ? 0 : 4) + (x.photo == nil ? 0 : 2) + (x.saysDeveloper ? 1 : 0) }, d = worth(b) > worth(a) ? Twins(from: a, into: b, app: m.app) : Twins(from: b, into: a, app: m.app)
            if settings.apart?.contains(d.key) != true { return d }
        } }
        return nil
    }
    public func keepApart(_ d: Twins) { var s = settings; s.apart = (s.apart ?? []) + [d.key]; change(s) }
    /// Makes one card of two. The one that stays keeps its own switches, and answers to the other's name when it comes through the other's app.
    public func merge(_ from: Agent.ID, into: Agent.ID) {
        guard from != into, let a = team.first(where: { $0.id == from }), team.contains(where: { $0.id == into }) else { return }
        remove(a)
        change(into) { x in
            x.makers += a.makers.filter { m in !x.makers.contains { $0.mark == m.mark } }
            x.also = (x.also ?? []) + [a.name] + (a.also ?? []); if x.photo == nil { x.photo = a.photo }
        }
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
        guard !phones.isEmpty, settings.address != nil else { return "It also needs your face on your phone. Add your phone in Setup first." }
        guard reached else { return "Your phone can't reach this Mac right now. Look at the address in Setup." }
        if let t = trump { answer(t, .stopped) }
        let what = "It gets into MacBridge's own folders, like a developer."
        let ask = Ask(id: "trump-\(newNumber())", agent: a.name, title: "hold your trump card for an hour", quote: what, note: "You just gave it on your Mac. It ends by itself.", why: "", full: what, there: true, made: time.now(), until: time.now().addingTimeInterval(Ask.patience))
        trump = ask; buzz(ask)
        let watching = Task { await watch(ask) }; defer { watching.cancel() }
        if ask.answer == nil { await withCheckedContinuation { ask.waiting.append($0) } }
        guard ask.answer == .yes, !shut, let now = team.first(where: { $0.id == id }), !now.resting else { return ask.answer == .late ? "Your phone didn't answer in time." : ask.answer == .no ? "You said no on your phone." : "It was cancelled." }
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
