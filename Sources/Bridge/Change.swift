import Foundation

/// The owner wants developers to be able to do everything except see a secret. So they may change MacBridge's own settings and the cards in Your team,
/// and each change takes both: the owner's finger on this Mac, and then the owner's face on the phone. One without the other is nothing.
/// Keys, phones, ways in and the address aren't in here: they're what that yes rests on.
struct Wish: Sendable {
    struct Card: Sendable {
        let id: Agent.ID, name: String; var group: String?, role: String?, paused: Bool?, powers: Set<Power>?, apps: [String]?
        func on(_ a: inout Agent) { if let group { a.group = group }; if let role { a.role = role }; if let powers { a.powers = powers }; if let apps { a.apps = apps } }
    }
    private(set) var assignments: [Settings.Assignment]?
    private(set) var merge: Gate.Merge?
    private var versions: [String: Files.Version] = [:]
    func unchanged() -> Bool { versions.allSatisfy { Places.real($0.key, home: "/") == $0.key && Files.version($0.key) == $0.value } }

    private(set) var work: [String]?, guarded: [String]?, secret: [String]?, own: [String]?, trash: String?, seeing: Bool?, pressing: Bool?, cards: [Card] = []

    /// Anything that isn't exactly right is refused before the owner is asked, so what the owner reads is all there is to it.
    init(_ settings: JSON, _ agents: JSON, now s: Settings, team: [Agent], home: String) throws {
        for (key, v) in try Self.fields(settings, "settings") {
            func folders(_ old: [String], files: Bool = false) throws -> [String] {
                var out: [String] = []
                for x in try Self.list(v, key) {
                    let p = try Self.folder(x, old, home, files: files)
                    if !out.contains(p) { out.append(p) }
                }
                return out
            }
            switch key {
            case "work": work = try folders(s.work)
            case "guarded": guarded = try folders(s.guarded.map(\.path), files: true)
            case "secret": secret = try folders(s.secret, files: true)
            case "assignments":
                guard case .array(let rows) = v else { throw Self.odd(key) }
                var rules: [Settings.Assignment] = [], roots: [String] = []
                for row in rows {
                    guard case .object(let fields) = row, fields.count == 3,
                          let typed = row["path"].string, let name = row["agent"].string,
                          let value = row["mode"].string, let mode = Settings.Assignment.Mode(rawValue: value),
                          team.filter({ $0.isCalled(name) }).count == 1,
                          let id = team.first(where: { $0.name == name })?.stableID,
                          team.filter({ $0.stableID == id }).count == 1 else { throw Self.odd(key) }
                    let path = try Self.folder(typed, [], home), at = Settings.fixed(path, home: home)
                    guard !path.contains("{"), at == Places.real(path, home: home), Settings.Folder(at) != nil,
                          !roots.contains(where: { Places.inside(at, $0) || Places.inside($0, at) }) else { throw Self.odd(key) }
                    roots.append(at); rules.append(.init(path: path, agent: id, mode: mode))
                }
                assignments = rules
            case "own": own = try folders(s.own ?? [])
            case "trash": guard let t = v.string else { throw Self.odd(key) }; trash = t == Settings.macTrash ? t : try Self.folder(t, [s.trash], home); if trash?.contains("{") == true { throw Self.odd(key) }
            case "seeing": seeing = try Self.flag(v, key)
            case "pressing": pressing = try Self.flag(v, key)
            default: throw Refusal("`\(Plain.clean(key, 40))` can't be changed here. What can: work, guarded, secret, assignments, own, trash, seeing and pressing. The rest is \(s.owner)'s, in Setup.")
            }
        }
        func added(_ paths: [String]?, _ old: [String]) -> [String] { (paths ?? []).filter { !old.contains($0) } }
        let fresh = added(work, s.work) + added(guarded, s.guarded.map(\.path)) + added(secret, s.secret) + added(own, s.own ?? [])
        for p in fresh + (assignments ?? []).map(\.path) {
            let at = Settings.fixed(p, home: home)
            guard let version = Files.version(at) else { throw Self.odd(p) }
            versions[at] = version
        }
        let changes = try Self.fields(agents, "cards")
        for (name, v) in changes {
            let same = team.filter { $0.isCalled(name) }; guard same.count == 1, let a = same.first else { throw Refusal(same.isEmpty ? "There's no card called \(Plain.clean(name, 24))." : "Two cards are called \(same[0].name), so \(s.owner) has to change them in Your team.") }
            var card = Card(id: a.id, name: a.name)
            let edits = try Self.fields(v, name)
            for (key, v) in edits {
                switch key {
                case "mergeInto":
                    guard changes.count == 1, edits.count == 1, try Self.fields(settings, "settings").isEmpty,
                          name == a.name, let target = v.string, team.filter({ $0.isCalled(target) }).count == 1,
                          let b = team.first(where: { $0.name == target }),
                          [name, target].allSatisfy({ !$0.isEmpty && Plain.clean($0, 40) == $0 }),
                          let plan = Gate.Merge(a, b, settings: s) else {
                        throw Refusal("Ask to merge just two different cards by their exact names. Neither can have a reserved folder.")
                    }
                    merge = plan
                    return
                case "group", "role": guard let t = v.string, !t.isEmpty, Plain.clean(t, 40) == t else { throw Self.odd(key) }; if key == "group" { card.group = t } else { card.role = t }
                case "paused": card.paused = try Self.flag(v, key)
                case "powers": card.powers = Set(try Self.list(v, key).map { x in guard let p = Power.allCases.first(where: { $0.rawValue.lowercased() == x.lowercased() }) else { throw Self.odd(key) }; return p })
                case "apps": card.apps = try Self.list(v, key).map { x in guard x.wholeMatch(of: /[A-Za-z0-9.-]{3,120}/) != nil else { throw Self.odd(key) }; return x }
                default: throw Refusal("`\(Plain.clean(key, 40))` on a card can't be changed here. What can: group, role, paused, powers, apps or mergeInto.")
                }
            }
            cards.append(card)
        }
    }
    private static func odd(_ key: String) -> Refusal { Refusal("`\(Plain.clean(key, 40))` isn't written the right way.") }
    /// An app that still has an older list of the tools sends an object as text, so that counts too.
    private static func fields(_ j: JSON, _ what: String) throws -> [(key: String, value: JSON)] { if j == .null { return [] }; guard case .object(let o) = j.string.flatMap({ JSON.parse(Data($0.utf8)) }) ?? j else { throw odd(what) }; return o.sorted { $0.key < $1.key } }
    private static func flag(_ j: JSON, _ key: String) throws -> Bool { guard let b = j.bool else { throw odd(key) }; return b }
    private static func list(_ j: JSON, _ key: String) throws -> [String] { guard case .array(let v) = j else { throw odd(key) }; return try v.map { guard let s = $0.string else { throw odd(key) }; return s } }
    /// A line that's in the list already may stay as it is. A new one has to be a real folder, written plainly: no way back up, no shortcut to somewhere else, nothing hidden in the name.
    private static func folder(_ typed: String, _ old: [String], _ home: String, files: Bool = false) throws -> String {
        if old.contains(typed) { return typed }
        guard let p = Places.line(typed, home: home, allowFile: files), !p.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }), Plain.shown(p) == p, !p.unicodeScalars.contains(where: { $0.value < 32 }) else { throw Refusal("\(Plain.clean(typed)) isn't a folder here. Write it out in full, with [app] for one folder per app and [their name] where each agent has its own.") }
        if old.contains(p) { return p }
        // Agents can leave a shortcut anywhere they work. So the name has to be the folder itself, and after it only what stands for an app or an agent.
        let part = p.components(separatedBy: "/{"), at = Places.real(part[0], home: home), said = part[0].hasPrefix("~/") ? Places.real("~", home: home) + part[0].dropFirst() : part[0]
        guard at == said else { throw Refusal("\(Places.words(p)) is only a shortcut. The folder itself is \(Plain.shown(at)).") }
        guard (Files.isFolder(at) || files && part.count == 1 && Files.isThere(at)), part.dropFirst().allSatisfy({ $0 == "app}" || $0 == "agent}" }) else { throw Refusal("Nothing can come after [app] or [their name].") }
        return p
    }

    func on(_ s: inout Settings) {
        if let assignments { s.assignments = assignments.isEmpty ? nil : assignments }
        if let work { s.work = work }; if let secret { s.secret = secret }; if let own { s.own = own }; if let trash { s.trash = trash }
        if let guarded { s.guarded = Settings.Guarded.list(guarded, from: s.guarded) }
        if let seeing { s.noSeeing = !seeing }; if let pressing { s.noPressing = !pressing }
    }
}

extension Settings.Guarded {
    /// The lines that stay keep their label, and a new one gets its folder's name.
    public static func list(_ paths: [String], from was: [Settings.Guarded]) -> [Settings.Guarded] { paths.map { p in was.first { $0.path == p } ?? .init(path: p, label: "your \((p as NSString).lastPathComponent)") } }
}

extension Gate {
    /// Everything a wish could change, one plain line each. The request is what's different between two of these.
    func lines(_ wish: Wish? = nil) -> [String] {
        if let plan = wish?.merge { return lines() + [plan.summary] }
        var s = settings, people = team; wish?.on(&s)
        for c in wish?.cards ?? [] { if let i = people.firstIndex(where: { $0.id == c.id }) { c.on(&people[i]); if let p = c.paused { people[i].resting = p } } }
        func yes(_ off: Bool?) -> String { off == true ? "no" : "yes" }
        let reserved = (s.assignments ?? []).map { rule in
            let name = people.first { $0.stableID == rule.agent }?.name ?? "a removed card"
            return rule.mode == .write ? "only \(name) may change \(rule.path)" : "only \(name) may read or change \(rule.path)"
        }
        return reserved + s.work.map { "agents work freely in \(Places.words($0))" } + s.guarded.map { "a change always asks in \(Places.words($0.path))" } + s.secret.map { "private: \(Places.words($0))" } + (s.own ?? []).map { "only for developers: \(Places.words($0))" }
            + ["old versions go to \(s.trash)", "agents may see apps: \(yes(s.noSeeing))", "agents may press buttons in apps: \(yes(s.noPressing))"]
            + people.flatMap { a in ["\(a.name) is in \(a.group)", "\(a.name) is on \(a.role)", "\(a.name) is \(a.resting ? "paused" : "not paused")", "\(a.name) may use \(a.powers.isEmpty ? "nothing" : a.powers.map(\.rawValue).sorted().joined(separator: ", "))"] + a.apps.sorted().map { "\(a.name) may use the app \($0)" } }
    }
    func grant(_ w: Wish) {
        for c in w.cards { let id = change(c.id) { c.on(&$0) }; if let p = c.paused, let a = team.first(where: { $0.id == id }) { setResting(a, p) } }
        var s = settings; w.on(&s); if s != settings { change(s) }
    }

    // MARK: Finger and face

    /// Why the phone can't answer right now, or nil.
    var noFace: String? { phones.isEmpty || settings.address == nil ? "It also needs your face on your phone. Add your phone in Setup first." : reached ? nil : "Your phone can't reach this Mac right now. Look at the address in Setup." }
    /// A request that only the phone can answer, with Face ID.
    func face(_ agent: String, title: String, quote: String, note: String, why: String, full: String) async -> Ask.Answer {
        if let t = trump { answer(t, .stopped) }
        let ask = Ask(id: "face-\(newNumber())", agent: agent, title: title, quote: quote, note: note, why: why, full: full, there: true, made: time.now(), until: time.now().addingTimeInterval(Ask.patience))
        trump = ask; buzz(ask)
        let watching = Task { await watch(ask) }; defer { watching.cancel() }
        if ask.answer == nil { await withCheckedContinuation { ask.waiting.append($0) } }
        return ask.answer ?? .late
    }
    /// For what matters most: the finger on this Mac first, then the face on the phone, about the very same words.
    func both(_ agent: String, title: String, quote: String, why: String, full: String) async throws -> Ask.Answer {
        if let noFace { throw Refusal(noFace) }
        let mac = await ask(agent, title: title, quote: quote, note: "Your finger here, then your face on your phone.", why: why, full: full, here: true)
        return mac == .yes ? await face(agent, title: title, quote: quote, note: "You said yes on your Mac. This is the second half.", why: why, full: full) : mac
    }
}

extension Toolbox {
    func change(_ a: JSON, _ c: Caller) async throws -> String {
        let (s, team, was) = await MainActor.run { (gate.settings, gate.team, gate.lines()) }
        let wish = try Wish(a["settings"], a["cards"], now: s, team: team, home: c.places.home), new = await gate.lines(wish)
        // The request is exactly what's different: every line that goes, and every line that comes.
        let more = was.reduce(into: new) { left, x in if let i = left.firstIndex(of: x) { left.remove(at: i) } }, gone = new.reduce(into: was) { left, x in if let i = left.firstIndex(of: x) { left.remove(at: i) } }
        guard !more.isEmpty || !gone.isEmpty else { throw Refusal("That's how it is already. Give `settings` or `cards` with what should be different.") }
        let full = Plain.shown((gone.map { "No longer: \($0)" } + more.map { "New: \($0)" }).joined(separator: "\n"))
        guard full.count <= Plain.longest else { throw Refusal("That's too much for \(s.owner) to read in one request. Split it.") }
        let yes = try await gate.both(c.name, title: "change MacBridge's settings", quote: Plain.clean(full.replacingOccurrences(of: "\n", with: ". ")), why: c.why, full: full)
        guard yes == .yes else { throw Refusal(await gate.refused(yes)) }
        try await c.commit {
            guard gate.settings == s, gate.team == team, gate.lines() == was, wish.unchanged() else { throw Refusal("Somebody changed Setup while this waited, so nothing was changed. Look at `status` and ask again.") }
            if let plan = wish.merge {
                guard gate.merge(plan.from, into: plan.into) else { throw Refusal("The cards changed. Ask again.") }
            } else { gate.grant(wish) }
        }
        await gate.done(c.name, "changed MacBridge's settings, with your finger and your face", full)
        return "Done:\n\(full)"
    }
}
