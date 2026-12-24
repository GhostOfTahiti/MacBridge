import Foundation
import Observation

public enum Power: String, Codable, Sendable, CaseIterable { case files = "Files", terminal = "Terminal", apps = "Apps", chrome = "Chrome" }

/// Who made the app that an agent speaks through, taken from its digital signature.
public struct Maker: Codable, Sendable, Equatable {
    public var name: String      // "OpenAI"
    public var app: String       // "Codex"
    public var mark: String      // the maker's signing id, or a fingerprint of the file when it isn't signed
    public var signed: Bool
    public init(name: String, app: String, mark: String, signed: Bool) { self.name = name; self.app = app; self.mark = mark; self.signed = signed }
    static let web = "web:"
    public var isWeb: Bool { mark.hasPrefix(Maker.web) }
    public var words: String { isWeb ? "\(app), over the internet" : signed ? "\(app), made by \(name)" : app }
}

public struct Agent: Codable, Sendable, Identifiable, Equatable {
    public var name: String, role: String, group: String, color: String
    public var photo: String?                  // a file name in the Photos folder
    public var makers: [Maker] = []            // approved with Touch ID
    public var powers: Set<Power> = Set(Power.allCases)
    public var resting = false
    public var apps: [String] = []             // apps it may use, by bundle id
    var developer: [String]?                   // the apps, by their mark, from which it may work on MacBridge itself. Each approved with Touch ID
    /// The owner gave it the role, such as "Developer". That alone opens nothing, because an app can call itself anything.
    var saysDeveloper: Bool { role.lowercased().split { !$0.isLetter }.contains { $0.hasPrefix("developer") } }
    public var isDeveloper: Bool { saysDeveloper && developer?.isEmpty == false }
    func isDeveloper(from m: Maker) -> Bool { saysDeveloper && developer?.contains(m.mark) == true }
    public var id: String { name + "/" + group }
    public init(name: String, role: String, group: String, color: String, photo: String? = nil) {
        self.name = name; self.role = role; self.group = group; self.color = color; self.photo = photo
    }
}

/// One finished thing, for History and for the lines on the water.
public struct Deed: Codable, Sendable, Identifiable, Equatable {
    public var id = UUID(), at = Date.now
    public var agent: String, what: String, detail: String
    public var count = 1
    public init(agent: String, what: String, detail: String = "") { self.agent = agent; self.what = what; self.detail = detail }
}

/// Something risky that waits for the owner.
@MainActor @Observable public final class Ask: Identifiable {
    /// `stopped`: the gate shut, or the owner took something back, before the yes was used.
    public enum Answer: Sendable, Equatable { case yes, no, late, stopped }
    public nonisolated let id: String
    public let agent: String, title: String, quote: String, note: String, why: String, made = Date.now
    /// Everything a yes allows, word for word: the whole command, every file, every changed line. `quote` is only its short form.
    public let full: String
    /// True when the short form leaves something out.
    var isLong: Bool { full != quote }
    /// What shows when the pointer rests on the text. Empty when the card already says it all.
    public var whole: String { !isLong ? "" : full.count > 4000 ? full.prefix(4000) + "\n… and \(full.count - 4000) more characters" : full }
    /// Only for the owner at this Mac, never from a phone.
    public let here: Bool
    /// A fresh random word. A phone signs it, so a yes fits this one request and no other.
    let word = Ask.word()
    nonisolated static func word() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).web }
    /// No answer by then counts as a no. Nil while the owner is away: then it waits.
    public internal(set) var until: Date?
    public internal(set) var answer: Answer?
    @ObservationIgnored var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var buzzed = false
    init(id: String, agent: String, title: String, quote: String, note: String, why: String, full: String, here: Bool, until: Date?) {
        self.id = id; self.agent = agent; self.title = title; self.quote = quote; self.note = note; self.why = why; self.full = full; self.here = here; self.until = until
    }
}

@MainActor @Observable public final class Gate {
    struct Saved: Codable { var settings: Settings; var team: [Agent]; var shut: Bool; var links: [Link]?; var phones: [Phone]? }
    public struct Working: Sendable, Equatable { public var doing: String; public var since: Date; public var last: Date }

    public private(set) var settings: Settings
    public private(set) var team: [Agent]
    public private(set) var shut: Bool
    public private(set) var asks: [Ask] = []
    public private(set) var deeds: [Deed] = []
    public private(set) var working: [String: Working] = [:]
    public private(set) var trouble: String?
    /// Apps in the cloud that may knock, whether the address answers, and until when somebody new may ask.
    public private(set) var links: [Link] = []
    public private(set) var reached = false
    public private(set) var expecting: Date?
    /// The owner's phones, the code while a new one may join, and whether the address knows about phones yet.
    public internal(set) var phones: [Phone] = []
    public internal(set) var pairing: Pairing?
    public private(set) var takesPhones = false
    @ObservationIgnored var toBuzz: [Ask] = []
    /// When the owner last used the keyboard, mouse or trackpad.
    @ObservationIgnored public var lastTouch: () -> Date = { .distantPast }
    @ObservationIgnored var lastBuzz = Date.distantPast
    /// Tests catch notifications here instead of sending them. False means the phone can't be reached there any more.
    @ObservationIgnored var onPush: ((JSON, Push.Place) async -> Bool)?
    @ObservationIgnored public var onOutside: ((_ newAddress: Bool) -> Void)?
    /// Set by the app from the keyboard, trackpad and screen lock.
    public var away = false { didSet { if away != oldValue { awayChanged() } } }
    public private(set) var awayFrom: Date?
    public private(set) var backAt: Date?
    @ObservationIgnored public var onAsk: ((Ask) -> Void)?
    @ObservationIgnored public var onDeed: ((Deed) -> Void)?

    public nonisolated let folder: String, person: String
    @ObservationIgnored var jobs: [String: Job] = [:]
    @ObservationIgnored var held: [String: Task<[Content], Error>] = [:]
    @ObservationIgnored var touched: [String: (agent: String, at: Date)] = [:]
    @ObservationIgnored private var number = 0
    /// What was refused or failed, for developers. Forgotten when MacBridge closes.
    @ObservationIgnored var trail: [String] = []

    public nonisolated static let home = NSHomeDirectory() + "/Library/Application Support/MacBridge"
    /// `person` is the home folder that "~" stands for. Tests use a pretend one.
    public init(folder: String = Gate.home, person: String = NSHomeDirectory()) {
        self.folder = folder; self.person = person
        try? FileManager.default.createDirectory(atPath: folder + "/History", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(atPath: folder + "/Photos", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        let file = folder + "/gate.json"
        if let d = FileManager.default.contents(atPath: file) {
            if let s = try? JSONDecoder().decode(Saved.self, from: d) { settings = s.settings; team = s.team; shut = s.shut; links = s.links ?? []; phones = s.phones ?? [] } else {
                // A broken file must never open the gate wider: keep it shut and say so.
                settings = .fresh; team = []; shut = true; trouble = "gate.json can't be read, so the gate stays shut."
            }
        } else { settings = .fresh; team = []; shut = false }
        loadToday()
    }

    // MARK: Saving

    func save() {
        guard trouble == nil else { return }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(Saved(settings: settings, team: team, shut: shut, links: links, phones: phones)) else { return }
        FileManager.default.createFile(atPath: folder + "/gate.new", contents: d, attributes: [.posixPermissions: 0o600])
        rename(folder + "/gate.new", folder + "/gate.json")
    }
    private func historyFile(_ day: Date) -> String { "\(folder)/History/\(Keep.stamp("yyyy-MM-dd", day)).jsonl" }
    /// One day's finished things, for developers.
    func history(_ day: String?) throws -> String {
        let day = day ?? Keep.stamp("yyyy-MM-dd", .now)
        guard day.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { throw Refusal("Write the day like 2026-12-24.") }
        let d = JSONDecoder(), all = (FileManager.default.contents(atPath: "\(folder)/History/\(day).jsonl") ?? Data()).split(separator: 10).compactMap { try? d.decode(Deed.self, from: Data($0)) }
        return all.isEmpty ? "Nothing on \(day)." : all.suffix(400).map { "\(Keep.stamp("HH:mm:ss", $0.at)) \($0.agent) \($0.what)" + ($0.detail.isEmpty ? "" : " | " + Plain.clean($0.detail, 160)) }.joined(separator: "\n")
    }
    private func loadToday() {
        let days = [Date.now.addingTimeInterval(-86_400), .now]
        let d = JSONDecoder()
        deeds = days.flatMap { day in
            (FileManager.default.contents(atPath: historyFile(day)) ?? Data()).split(separator: 10).compactMap { try? d.decode(Deed.self, from: Data($0)) }
        }.filter { $0.at > .now.addingTimeInterval(-86_400) }
    }

    // MARK: Team

    public func agent(_ name: String) -> Agent? { team.first { $0.name.caseInsensitiveCompare(name) == .orderedSame && !$0.makers.isEmpty } ?? team.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    /// The team entry that a maker's app speaks for. Two agents may share a name if different makers run them.
    func index(_ name: String, _ maker: Maker) -> Int? {
        let same = team.indices.filter { team[$0].name.caseInsensitiveCompare(name) == .orderedSame }
        return same.first { team[$0].makers.contains { $0.mark == maker.mark } } ?? same.first { team[$0].makers.isEmpty } ?? same.first
    }
    /// Whose picture this is, by its file name. "otto-travel.png" is Otto, and of two Ottos the one who does travel.
    public func owner(of file: String) -> Agent? {
        func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let said = words((file as NSString).deletingPathExtension)
        func fit(_ a: Agent) -> Int { words(a.name).count * 100 + words(a.role + " " + a.group).count { w in w.count > 3 && said.contains { $0.count > 3 && w.hasPrefix($0) } } }
        let named = team.filter { a in let n = words(a.name); return !n.isEmpty && n.allSatisfy(said.contains) }
        return named.reduce(nil) { best, a in best.map { fit(a) > fit($0) } ?? true ? a : best }
    }
    public func update(_ agent: Agent) {
        if team.contains(where: { $0.id == agent.id }) { return change(agent.id) { $0 = agent } }
        team.append(agent); save()
    }
    /// Changes one agent as it is right now, so nothing that happened since a card was opened is undone.
    public func change(_ id: Agent.ID, _ edit: (inout Agent) -> Void) {
        guard let i = team.firstIndex(where: { $0.id == id }) else { return }
        let was = team[i], old = was.name; edit(&team[i])
        // Getting the role or the app back needs a finger again.
        if let d = team[i].developer { let here = team[i].makers.map(\.mark); team[i].developer = team[i].saysDeveloper ? d.filter(here.contains) : nil }
        let now = team[i]
        if now.name != old {
            working[old] = nil
            for j in jobs.values where j.agent == old { j.stop("\(settings.owner) renamed \(old) to \(now.name).") }
        }
        if now.name != old || now.resting && !was.resting || was.isDeveloper && !now.isDeveloper || !was.powers.isSubset(of: now.powers) || was.apps.contains(where: { !now.apps.contains($0) }) || was.makers.contains(where: { m in !now.makers.contains { $0.mark == m.mark } }) { takeBack(old) }
        save()
    }
    /// Agents are told apart by name, so two can't share one.
    public func taken(_ name: String, except id: Agent.ID? = nil) -> Bool { team.contains { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    public func remove(_ agent: Agent) {
        team.removeAll { $0.id == agent.id }; working[agent.name] = nil; takeBack(agent.name)
        for j in jobs.values where j.agent == agent.name { j.stop("\(settings.owner) removed \(agent.name).") }
        save()
    }
    public func change(_ s: Settings) {
        let was = settings; settings = s; save()
        let tighter = was.work.contains { !s.work.contains($0) } || s.guarded.contains { !was.guarded.contains($0) } || s.secret.contains { !was.secret.contains($0) } || (s.own ?? []).contains { !(was.own ?? []).contains($0) } || s.noSeeing == true && was.noSeeing != true || s.noPressing == true && was.noPressing != true
        if tighter { takeBack(nil) }
        if s.address != was.address { onOutside?(true) }
    }
    public func places(for agent: String, developer: Bool = false) -> Places { Places(settings, agent: agent, home: person, support: folder, developer: developer) }

    // MARK: The internet

    func reach(_ on: Bool, phones: Bool = false) { if reached != on { reached = on }; if on { takesPhones = phones } }
    /// Lets apps in the cloud ask to connect for a while. Outside that time nobody's request gets through.
    public func expect(_ minutes: Double) { expecting = minutes > 0 ? .now.addingTimeInterval(minutes * 60) : nil; onOutside?(false) }
    public func remove(_ link: Link) {
        links.removeAll { $0.id == link.id }
        for i in team.indices where team[i].makers.contains(where: { $0.mark == link.maker.mark }) { team[i].makers.removeAll { $0.mark == link.maker.mark }; takeBack(team[i].name) }
        save(); onOutside?(false)
    }
    func join(_ app: String, _ host: String, number: String) async -> Link? {
        guard trouble == nil, !shut, let until = expecting, until > .now, !app.isEmpty else { return nil }
        guard await ask(app, title: "connect from the internet", quote: number, note: "The page you have open must show the same number. It goes to \(host).", why: "", here: true) == .yes else { return nil }
        let l = Link(app: app, host: host); links.append(l); expecting = nil; save(); onOutside?(false)
        return l
    }

    // MARK: The gate

    public func setShut(_ on: Bool) {
        guard trouble == nil || on else { return }
        shut = on; jobs.values.forEach { $0.freeze(on) }
        if on { takeBack(nil) }
        save()
    }

    /// The moment a call was let in. These numbers go up when the gate shuts, and for one agent when it loses something.
    /// Right before a call changes anything they must still be the same. So a yes can't outlive a shut gate, not even one that opened again.
    struct Stamp: Sendable, Equatable { let gate: Int, agent: Int }
    @ObservationIgnored private var shuts = 0
    @ObservationIgnored private var losses: [String: Int] = [:]
    func stamp(_ agent: String) -> Stamp { Stamp(gate: shuts, agent: losses[agent.lowercased()] ?? 0) }
    func still(_ agent: String, _ s: Stamp) throws { if shut || stamp(agent) != s { throw Refusal(refused(.stopped)) } }
    /// Checks and acts in one go. The gate can't shut in between, because shutting it happens on this same actor.
    func commit<T: Sendable>(_ agent: String, _ s: Stamp, _ act: @MainActor @Sendable () throws -> T) throws -> T { try still(agent, s); return try act() }
    /// Whatever waits for a yes is cancelled, for one agent or for everybody, and a yes that wasn't used yet stops counting.
    private func takeBack(_ agent: String?) {
        if let agent { losses[agent.lowercased(), default: 0] += 1 } else { shuts += 1 }
        for a in asks where agent == nil || a.agent.caseInsensitiveCompare(agent!) == .orderedSame { answer(a, .stopped) }
    }
    public func setResting(_ agent: Agent, _ on: Bool) {
        change(agent.id) { $0.resting = on }
        for j in jobs.values where j.agent == agent.name { j.freeze(on || shut) }
    }

    /// Runs before every single call. Throws unless this agent, from this app, may do this now.
    func admit(_ name: String, _ maker: Maker, power: Power?) async throws -> Agent {
        if let trouble { throw Refusal("MacBridge is shut: \(trouble)") }
        if shut { throw Refusal("The gate is shut. \(settings.owner) stopped all agents. Don't retry until told to.") }
        if index(name, maker).map({ team[$0].makers.contains { $0.mark == maker.mark } }) != true {
            let yes = await ask(name, title: "come in", quote: maker.app,
                note: maker.isWeb ? "Over the internet, through the \(maker.app) connection you approved." : maker.mark.hasPrefix("apple:") ? "A script on this Mac, not an app. Any script there could use this name." : maker.signed ? "Made by \(maker.name). Its signature checks out." : "This app isn't signed, so MacBridge can't tell who made it.", why: "", same: "join \(name) \(maker.mark)")
            guard yes == .yes else { throw Refusal(refused(yes)) }
            if let i = index(name, maker) { if !team[i].makers.contains(where: { $0.mark == maker.mark }) { team[i].makers.append(maker) } } else {
                var a = Agent(name: name, role: maker.app, group: "Agents", color: Self.colors.first { c in !team.contains { $0.color == c } } ?? "#A366FF")
                a.makers = [maker]; team.append(a)
            }
            save()
        }
        let a = team[index(name, maker)!]
        if a.resting { throw Refusal("\(settings.owner) paused \(a.name). Don't retry until told to.") }
        if let power, !a.powers.contains(power) { throw Refusal("\(settings.owner) switched off \(power.rawValue) for \(a.name).") }
        return a
    }
    public static let colors = ["#A366FF", "#5B9DFF", "#FF8A65", "#5BD68B", "#FF7FA6", "#3FCFC0", "#C9E265", "#7ED3FF", "#F58BE0", "#FFC59E", "#AEBBD0", "#C8B48A", "#F0525B"]

    // MARK: Asking

    private var same: [String: Ask] = [:]
    func refused(_ a: Ask.Answer) -> String {
        switch a {
        case .late: "\(settings.owner) didn't answer in time, so it's a no. Nothing changed. Carry on without it, or ask in chat."
        case .stopped where shut: "The gate is shut. \(settings.owner) stopped all agents, so this was cancelled. Don't retry until told to."
        case .stopped: "\(settings.owner) shut the gate or took something back while this waited, so it was cancelled. Don't retry unless told to."
        default: "\(settings.owner) said no. Nothing changed. Don't try another way round."
        }
    }

    /// Puts a request in front of the owner and waits. Two calls about the same thing share one request.
    /// `full` is what the owner reads when the short `quote` isn't all of it.
    func ask(_ agent: String, title: String, quote: String, note: String, why: String, full: String? = nil, same key: String? = nil, here: Bool = false) async -> Ask.Answer {
        guard !shut else { return .stopped }
        let a: Ask, now = stamp(agent)
        if let key, let old = same[key], old.answer == nil, old.full == full ?? quote { a = old } else {
            number += 1
            a = Ask(id: "ask-\(number)", agent: agent, title: title, quote: quote, note: note, why: why, full: full ?? quote, here: here, until: away ? nil : .now.addingTimeInterval(120))
            asks.append(a); if let key { same[key] = a }
            onAsk?(a); if away { buzz(a) }
            Task { await self.watch(a) }
        }
        if a.answer == nil { await withCheckedContinuation { a.waiting.append($0) } }
        return a.answer == .yes && (shut || stamp(agent) != now) ? .stopped : a.answer ?? .late
    }
    private func watch(_ a: Ask) async {
        while a.answer == nil {
            try? await Task.sleep(for: .seconds(1))
            // Nobody at the Mac answered, so the phone gets a try, and more time. Sooner when nobody has touched the Mac since.
            if a.until != nil, !a.buzzed, a.made < .now.addingTimeInterval(lastTouch() > a.made.addingTimeInterval(1) ? -30 : -8) { buzz(a); if a.buzzed { a.until = a.made.addingTimeInterval(300) } }
            if let u = a.until, u < .now, a.answer == nil { answer(a, .late) }
        }
    }
    /// A yes comes from the app after Touch ID, or from a phone whose signature was checked.
    public func answer(_ a: Ask, _ say: Ask.Answer) {
        guard a.answer == nil, say != .yes || !shut else { return }
        a.answer = say; asks.removeAll { $0.id == a.id }; same = same.filter { $0.value.id != a.id }
        a.waiting.forEach { $0.resume() }; a.waiting = []
    }
    private func awayChanged() {
        if away {
            awayFrom = .now; backAt = nil
            for a in asks where a.until != nil { a.until = nil; buzz(a) }
        } else { backAt = .now }
    }

    // MARK: What happened

    func note(_ agent: String, doing: String) {
        working[agent] = Working(doing: doing, since: working[agent].flatMap { $0.last > .now.addingTimeInterval(-900) ? $0.since : nil } ?? .now, last: .now)
    }
    func done(_ agent: String, _ what: String, _ detail: String = "") {
        var d = Deed(agent: agent, what: what, detail: detail)
        // The same thing again within ten minutes adds to the last line instead of filling the list.
        if let last = deeds.last, last.agent == agent, last.what == what, last.detail == detail, last.at > .now.addingTimeInterval(-600) { d.count = last.count + 1; d.id = last.id }
        deeds.append(d); deeds.removeAll { $0.at < .now.addingTimeInterval(-86_400) }
        let file = historyFile(.now)
        if Darwin.access(file, F_OK) != 0 { FileManager.default.createFile(atPath: file, contents: nil, attributes: [.posixPermissions: 0o600]) }
        if let h = FileHandle(forWritingAtPath: file), let j = try? JSONEncoder().encode(d) { _ = try? h.seekToEnd(); try? h.write(contentsOf: j + [10]); try? h.close() }
        onDeed?(d)
    }
    fileprivate func show(_ d: [Deed]) { deeds = d }
    /// For each agent, how many things it finished in each of the last twelve five-minute slots, newest first.
    public func lastHour() -> [String: [Int]] {
        var out: [String: [Int]] = [:]
        for d in deeds.reversed() {
            let i = Int(-d.at.timeIntervalSinceNow / 300)
            if i > 11 { break }
            if i >= 0 { out[d.agent, default: Array(repeating: 0, count: 12)][i] += 1 }
        }
        return out
    }

    /// Tells an agent if a colleague changed the same file or project in the last ten minutes.
    func neighbour(_ agent: String, _ path: String) -> String? {
        guard let t = touched[path], t.agent != agent, t.at > .now.addingTimeInterval(-600) else { return nil }
        let m = Int(-t.at.timeIntervalSinceNow / 60)
        return "\(t.agent) changed this \(m == 0 ? "just now" : "\(m) min ago"). Read it again before you change more."
    }
    func touch(_ agent: String, _ paths: [String]) { for p in paths { touched[p] = (agent, .now) } }

    // MARK: Small memories, all forgotten when MacBridge closes

    @ObservationIgnored private var reads: [String: Double] = [:]
    @ObservationIgnored private var passes: [String: Date] = [:]
    @ObservationIgnored private var turns: [String: (agent: String, until: Date)] = [:]
    func saw(_ agent: String, _ path: String) { reads["\(agent)|\(path)"] = Files.modified(path) }
    func seen(_ agent: String, _ path: String) -> Double? { reads["\(agent)|\(path)"] }
    func started(_ j: Job) { jobs[j.id] = j }
    func ended(_ j: Job) { jobs[j.id] = nil }

    func recent(_ pass: String) -> Bool { (passes[pass] ?? .distantPast) > .now }
    func allow(_ agent: String, _ app: String, always: Bool) {
        passes["\(agent) \(app)"] = .now.addingTimeInterval(600)
        if always, let i = team.firstIndex(where: { $0.name == agent && !$0.makers.isEmpty }), !team[i].apps.contains(app) { team[i].apps.append(app); save() }
    }
    /// One agent at a time in each app. The turn ends after 20 quiet seconds.
    func turn(_ agent: String, _ app: String, _ name: String) async throws {
        for _ in 0..<30 {
            guard let t = turns[app], t.agent != agent, t.until > .now else { turns[app] = (agent, .now.addingTimeInterval(20)); return }
            try await Task.sleep(for: .seconds(1))
        }
        throw Refusal("\(turns[app]?.agent ?? "Another agent") is using \(name). Do something else and try again in a minute.")
    }

    func newTicket() -> String { number += 1; return "t\(number)" }
}

// MARK: Made-up activity for `MacBridge demo`. It only works on a throwaway folder.
extension Gate {
    private var isDemo: Bool { folder.contains("/MacBridge-demo-") }
    public func pretend(_ names: [String]) {
        guard isDemo else { return }
        let what = [("wrote the plan for today", "14 new lines in Plan.md"), ("changed 3 files in Lighthouse", "Release note.md\nLinks.swift\nLinks test.swift"), ("sorted 26 emails", "19 into folders\n7 left for you"), ("added left-pad inside Lighthouse", "Checked against known malware first. Nothing found."), ("moved old screenshots to the trash", "48 files, 96 MB")]
        let shape = [[3, 6, 5, 9, 8, 2, 3, 4, 6, 5, 2, 3], [4, 9, 14, 6, 12, 5, 1, 8, 11, 4, 2, 5], [2, 7, 8, 3, 5, 5, 3, 4, 7, 5, 1, 2]]
        var all: [Deed] = []
        for (i, n) in names.prefix(3).enumerated() { for (slot, k) in shape[i].enumerated() { for j in 0..<k { var d = Deed(agent: n, what: what[(i + slot) % 5].0, detail: what[(i + slot) % 5].1); d.at = .now.addingTimeInterval(-Double(slot * 300 + j * 9 + 20)); all.append(d) } } }
        var one: [String: UUID] = [:]
        for i in all.indices { let k = all[i].agent + all[i].what; if let id = one[k] { all[i].id = id } else { one[k] = all[i].id } }
        show(all.sorted { $0.at < $1.at })
        for (i, n) in names.prefix(3).enumerated() { working[n] = Working(doing: ["Planning tomorrow", "Running the Lighthouse tests", "Reading the plan"][i], since: .now.addingTimeInterval([-2300, -1450, -680][i]), last: .now.addingTimeInterval(Double(-i))) }
    }
    public func pretendOutside() { if isDemo { settings.address = "macbridge.example.com"; reach(true, phones: true); phones = [Phone(id: "demo", name: "iPhone", made: .now.addingTimeInterval(-86_400 * 3), passkey: Data(), place: nil)]; links = [("ChatGPT", 9), ("Claude", 6), ("Grok", 2)].map { Link(app: $0.0, host: "", made: .now.addingTimeInterval(-86_400 * $0.1)) } } }
    public func pretendDeed(_ n: String) { if isDemo { done(n, "changed a file in Lighthouse"); note(n, doing: ["Saving three files", "Fixing a broken link", "Checking a page in Chrome", "Comparing two screenshots"].randomElement()!) } }
    public func pretendAsk(_ n: String, second: Bool = false, long: Bool = false, away on: Bool = false) {
        guard isDemo else { return }
        away = on
        if long {
            let c = "cd ~/MacBridge/Projects/Lighthouse\nnpm run build\nnpm test\n\n# put the new version online\nrsync -av --delete dist/ web@lighthouse.example:/srv/lighthouse/\nssh web@lighthouse.example 'systemctl restart lighthouse'\n\ngit tag v2.4.0\ngit push origin main --tags\necho \"Lighthouse 2.4.0 is online\""
            Task { _ = await ask(n, title: "send Lighthouse to GitHub", quote: Plain.clean(c), note: "In ~/MacBridge/Projects/Lighthouse. This runs without the wall.", why: "The tests pass, so it's ready to share.", full: c) }
            return
        }
        Task { _ = second ? await ask(n, title: "delete Old builds for good", quote: "Old builds", note: "214 files, 1.2 GB, inside Lighthouse", why: "These are leftovers from last week.")
            : await ask(n, title: "change your Agents rules", quote: "Ask before you send an email.", note: "One new line in Team.md", why: "You told me this in chat today.") }
    }
}

