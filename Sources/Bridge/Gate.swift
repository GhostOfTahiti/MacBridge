import Foundation
import Observation

public enum Power: String, Codable, Sendable, CaseIterable { case files = "Files", terminal = "Terminal", apps = "Apps", chrome = "Chrome" }

/// Who made the app that an agent speaks through, taken from its digital signature.
public struct Maker: Codable, Sendable, Equatable {
    public var name: String      // "OpenAI"
    public var app: String       // "Codex"
    public var mark: String      // the maker's signing id, or a fingerprint of the file when it isn't signed
    public var signed: Bool
    public var last: Date?       // when an agent last came in this way
    public init(name: String, app: String, mark: String, signed: Bool) { self.name = name; self.app = app; self.mark = mark; self.signed = signed }
    static let web = "web:"
    public var isWeb: Bool { mark.hasPrefix(Maker.web) }
    /// The same way in, whenever it was last used.
    public static func == (a: Maker, b: Maker) -> Bool { a.mark == b.mark && a.name == b.name && a.app == b.app && a.signed == b.signed }
    public var words: String { isWeb ? "\(app), over the internet" : signed ? "\(app), made by \(name)" : app }
}

public struct Agent: Codable, Sendable, Identifiable, Equatable {
    public var name: String, role: String, group: String, color: String
    public var stableID: UUID? = UUID()
    // Keep the owner's words under the old key so an older app can read and edit them.
    public var title: String { get { role } set { role = newValue } }
    public var platform: String { makers.map(\.app).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }
    public var otherTitles: [String]?
    public var photo: String?                  // a file name in the Photos folder
    public var makers: [Maker] = []            // approved with Touch ID
    public var powers: Set<Power> = Set(Power.allCases)
    public var resting = false
    public var apps: [String] = []             // apps it may use, by bundle id
    public var also: [String]?                 // names of cards that were merged into this one
    var developer: [String]?                   // the apps, by their mark, from which it may work on MacBridge itself. Each approved with Touch ID
    /// The owner put it in a group such as "Developers". That alone opens nothing: each app also needs one Touch ID.
    public static func isDevelopers(_ group: String) -> Bool { group.lowercased().split { !$0.isLetter }.contains { $0.hasPrefix("developer") } }
    var saysDeveloper: Bool { Agent.isDevelopers(group) }
    public var isDeveloper: Bool { saysDeveloper && developer?.isEmpty == false }
    func isDeveloper(from m: Maker) -> Bool { saysDeveloper && developer?.contains(m.mark) == true }
    func isCalled(_ n: String) -> Bool { Places.fold(name) == Places.fold(n) }
    func wasCalled(_ n: String) -> Bool { also?.contains { Places.fold($0) == Places.fold(n) } == true }
    public var id: String { name + "/" + group }
    public init(name: String, role: String, group: String, color: String, photo: String? = nil) {
        self.name = name; self.role = role; self.group = group; self.color = color; self.photo = photo
    }
}

/// One finished thing, for History and for the lines on the water.
public struct Deed: Sendable, Identifiable, Equatable {
    public var id = UUID(), at = Date.now
    public var agent: String, what: String, detail: String
    public var count = 1
    public init(agent: String, what: String, detail: String = "") { self.agent = agent; self.what = what; self.detail = detail }
    init?(_ j: JSON) {
        guard let i = j["id"].string.flatMap(UUID.init), let t = j["at"].number, let a = j["agent"].string, let w = j["what"].string else { return nil }
        self.init(agent: a, what: w, detail: j["detail"].string ?? ""); id = i; at = Date(timeIntervalSinceReferenceDate: t); count = j["count"].int ?? 1
    }
    var json: JSON { ["id": .string(id.uuidString), "at": .number(at.timeIntervalSinceReferenceDate), "agent": .string(agent), "what": .string(what), "detail": .string(detail), "count": .number(Double(count))] }
}

/// What time it is, and waiting. Tests bring their own, so nothing there depends on how busy a Mac is.
public struct Time: Sendable {
    public var now: @Sendable () -> Date = { .now }
    public var wait: @MainActor @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    public init() {}
}

/// Something risky that waits for the owner.
@MainActor @Observable public final class Ask: Identifiable {
    /// `stopped`: the gate shut, or the owner took something back, before the yes was used.
    public enum Answer: Sendable, Equatable { case yes, no, late, stopped }
    public nonisolated let id: String
    public let agent: String, title: String, quote: String, note: String, why: String, made: Date
    /// Everything a yes allows, word for word: the whole command, every file, every changed line. `quote` is only its short form.
    public let full: String
    public let fileReview: FileReview?
    /// True when the short form leaves something out.
    var isLong: Bool { full != quote }
    /// What shows when the pointer rests on the text. Empty when the card already says it all.
    public var whole: String { !isLong ? "" : full.count > 4000 ? full.prefix(4000) + "\n… and \(full.count - 4000) more characters" : full }
    /// Only for the owner at this Mac, never from a phone.
    public let here: Bool
    /// The other way round: only a phone can say yes, with Face ID.
    public let there: Bool
    /// What the command does in plain words. Empty when MacBridge doesn't know every part of it.
    public let plain: String
    /// How long there is to answer: five minutes. Two when a web page or a phone waits on the line, because those give up sooner.
    public nonisolated static let patience = 300.0, short = 120.0
    public let lasts: Double
    /// A fresh random word. A phone signs it, so a yes fits this one request and no other.
    let word = Ask.word()
    nonisolated static func word() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).web }
    /// No answer by then counts as a no. Nil while the owner is away: then it waits.
    public internal(set) var until: Date?
    public internal(set) var answer: Answer?
    @ObservationIgnored var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var buzzed = false
    init(id: String, agent: String, title: String, quote: String, note: String, why: String, full: String, fileReview: FileReview? = nil, plain: String = "", here: Bool = false, there: Bool = false, lasts: Double = Ask.patience, made: Date, until: Date?) {
        self.id = id; self.agent = agent; self.title = title; self.quote = quote; self.note = note; self.why = why; self.full = full; self.fileReview = fileReview; self.plain = plain; self.here = here; self.there = there; self.lasts = lasts; self.made = made; self.until = until
    }
}

@MainActor @Observable public final class Gate {
    struct Saved: Codable { var settings: Settings; var team: [Agent]; var shut: Bool; var links: [Link]?; var phones: [Phone]? }
    public struct Working: Sendable, Equatable { public var doing: String; public var since: Date; public var last: Date }

    public private(set) var settings: Settings
    public internal(set) var team: [Agent]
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
    /// Who holds the trump card and until when, and the request for one while the phone hasn't answered. Forgotten when MacBridge closes.
    public internal(set) var trumps: [Agent.ID: Held] = [:]
    public internal(set) var trump: Ask?
    @ObservationIgnored var toBuzz: [Ask] = []
    /// When the owner last used the keyboard, mouse or trackpad.
    @ObservationIgnored public var lastTouch: () -> Date = { .distantPast }
    @ObservationIgnored var lastBuzz = Date.distantPast
    /// Tests catch notifications here instead of sending them. False means the phone can't be reached there any more.
    @ObservationIgnored var onPush: (@MainActor (JSON, Push.Place) async -> Bool)?
    @ObservationIgnored public var onOutside: ((_ newAddress: Bool) -> Void)?
    /// Set by the app from the keyboard, trackpad and screen lock.
    public var away = false { didSet { if away != oldValue { awayChanged() } } }
    public private(set) var awayFrom: Date?
    public private(set) var backAt: Date?
    @ObservationIgnored public var onAsk: ((Ask) -> Void)?
    @ObservationIgnored public var onDeed: ((Deed) -> Void)?

    public nonisolated let folder: String, person: String
    @ObservationIgnored var time = Time()
    @ObservationIgnored var jobs: [String: Job] = [:]
    @ObservationIgnored var held: [String: Task<[Content], Error>] = [:]
    @ObservationIgnored var touched: [String: (agent: String, at: Date)] = [:]
    @ObservationIgnored private var number = 0
    @ObservationIgnored var fileHours: [Agent.ID: FileHour] = [:]
    @ObservationIgnored private var fileRules: [UUID?: Int] = [:]
    func fileRevision(_ card: Agent) -> Int { fileRules[nil, default: 0] + fileRules[card.stableID, default: 0] }
    /// What was refused or failed, for developers. Forgotten when MacBridge closes.
    @ObservationIgnored var trail: [String] = []

    public nonisolated static let home = NSHomeDirectory() + "/Library/Application Support/MacBridge"
    /// `person` is the home folder that "~" stands for. Tests use a pretend one.
    public init(folder: String = Gate.home, person: String = NSHomeDirectory()) {
        self.folder = folder; self.person = person
        if folder.isEmpty { settings = .fresh; team = []; shut = false; return }      // only in memory, for trying things out quickly
        try? FileManager.default.createDirectory(atPath: folder + "/History", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(atPath: folder + "/Photos", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        let file = folder + "/gate.json"
        if let d = FileManager.default.contents(atPath: file) {
            if let s = try? JSONDecoder().decode(Saved.self, from: d),
               Set(s.team.compactMap(\.stableID)).count == s.team.compactMap(\.stableID).count,
               (s.settings.assignments ?? []).allSatisfy({ s.settings.folders?[$0.path] != nil }) {
                settings = s.settings.fromDisk; team = s.team; shut = s.shut; links = s.links ?? []; phones = s.phones ?? []
                settings.rememberFolders(home: person)
                bringAlong(d, learnedFolders: settings.folders != s.settings.folders)
            } else {
                // A broken file must never open the gate wider: keep it shut and say so.
                settings = .fresh; team = []; shut = true; trouble = "gate.json can't be read, so the gate stays shut."
            }
        } else { settings = .fresh; team = []; shut = false }
        deeds = [-86_400, 0].flatMap { Gate.read(historyFile(.now.addingTimeInterval($0)), once: false).reversed() }.filter { $0.at > .now.addingTimeInterval(-86_400) }
    }

    /// Migrate older Trash settings and give each existing card its own permanent identity.
    private func bringAlong(_ old: Data, learnedFolders: Bool) {
        let missing = team.indices.filter { team[$0].stableID == nil }
        guard settings.made == nil || !missing.isEmpty || learnedFolders else { return }
        func stop() {
            shut = true; trouble = "Couldn’t save your existing permissions. The gate stays shut."
        }
        if settings.made == nil {
            var backup = folder + "/gate before 1.1.0.json"
            if let earlier = FileManager.default.contents(atPath: backup), earlier != old {
                backup = folder + "/gate before 1.1.0 \(UUID()).json"
            }
            if !FileManager.default.fileExists(atPath: backup) {
                guard FileManager.default.createFile(atPath: backup, contents: old, attributes: [.posixPermissions: 0o600]) else { return stop() }
            }
            guard FileManager.default.contents(atPath: backup) == old else { return stop() }
            if !settings.usesMacTrash { settings.oldTrash = settings.trash; settings.trash = Settings.macTrash }
            settings.made = "1.1.0"
        }
        // An old app may have rewritten the file. Never recover permissions by matching names.
        let ids = missing.map { _ in UUID() }
        do { try recoverWebsiteRestrictions(for: ids) } catch { return stop() }
        for (i, id) in zip(missing, ids) { team[i].stableID = id }
        if !save() { stop() }
    }

    // MARK: Saving

    @discardableResult func save() -> Bool {
        guard trouble == nil, !folder.isEmpty else { return false }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(Saved(settings: settings.forDisk, team: team, shut: shut, links: links, phones: phones)),
              FileManager.default.createFile(atPath: folder + "/gate.new", contents: d, attributes: [.posixPermissions: 0o600]) else { return false }
        return rename(folder + "/gate.new", folder + "/gate.json") == 0
    }
    private nonisolated func historyFile(_ day: Date) -> String { "\(folder)/History/\(Keep.stamp(Keep.day, day)).jsonl" }
    /// One day's finished things, for developers.
    func history(_ day: String?) throws -> String {
        let day = day ?? Keep.stamp(Keep.day)
        guard day.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { throw Refusal("Write the day like 2026-12-24.") }
        let all = Gate.read("\(folder)/History/\(day).jsonl", once: false).prefix(400).reversed()
        return all.isEmpty ? "Nothing on \(day)." : all.map { "\(Keep.stamp("%H:%M:%S", $0.at)) \($0.agent) \($0.what)" + ($0.detail.isEmpty ? "" : " | " + Plain.clean($0.detail, 160)) }.joined(separator: "\n")
    }
    /// Everything finished on one day, newest first. A thing that was repeated is there once.
    public nonisolated func day(_ day: Date) -> [Deed] { Gate.read(historyFile(day)) }
    /// The days that have something, newest first.
    public nonisolated func days() -> [Date] {
        Files.names(folder + "/History").sorted(by: >).compactMap { n in var t = tm(); t.tm_isdst = -1; return n.hasSuffix(".jsonl") && strptime(n, Keep.day, &t) != nil ? Date(timeIntervalSince1970: Double(mktime(&t))) : nil }
    }
    /// Looks through every day, newest first, until it has enough. Several days at once.
    public nonisolated func search(_ words: String, agent: String? = nil, most: Int = 300, cancelled: @Sendable () -> Bool = { false }) -> [Deed] {
        guard !cancelled() else { return [] }
        let want = words.split(whereSeparator: \.isWhitespace).map(String.init), files = days().map(historyFile), who = agent.map(Places.fold); var out: [Deed] = []
        for from in stride(from: 0, to: files.count, by: 32) where out.count < most {
            guard !cancelled() else { return [] }
            let some = files[from..<min(files.count, from + 32)], found = Box<[Int: [Deed]]>(); found.value = [:]; let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: some.count) { i in
                guard !cancelled() else { return }
                let d = Gate.read(some[from + i], having: want).filter { x in (who == nil || who == Places.fold(x.agent)) && want.allSatisfy { "\(x.agent) \(x.what) \(x.detail)".localizedCaseInsensitiveContains($0) } }
                if !d.isEmpty { lock.withLock { found.value?[i] = d } }
            }
            guard !cancelled() else { return [] }
            out += some.indices.flatMap { found.value?[$0 - from] ?? [] }
        }
        return Array(out.prefix(most))
    }
    /// One day from the disk, newest first. A line that can't have the words isn't even understood: that's what takes the time.
    private nonisolated static func read(_ file: String, once: Bool = true, having words: [String] = []) -> [Deed] {
        let d = FileManager.default.contents(atPath: file) ?? Data(); var seen = Set<UUID>()
        let plain: (UInt8) -> Bool = { $0 > 32 && $0 < 127 && $0 != 34 && $0 != 47 && $0 != 92 }, sure = words.map { Array($0.lowercased().utf8) }.filter { $0.allSatisfy(plain) }, low = sure.isEmpty ? d : Data(d.map { $0 >= 65 && $0 <= 90 ? $0 | 32 : $0 })
        return low.split(separator: 10).reversed().compactMap { l in
            if !sure.isEmpty, l.allSatisfy({ $0 < 128 }), !sure.allSatisfy({ w in l.withUnsafeBytes { memmem($0.baseAddress, $0.count, w, w.count) != nil } }) { return nil }
            return JSON.parse(d[l.startIndex..<l.endIndex]).flatMap(Deed.init)
        }.filter { !once || seen.insert($0.id).inserted }
    }

    // MARK: Team

    public func agent(_ name: String) -> Agent? { team.first { $0.isCalled(name) && !$0.makers.isEmpty } ?? team.first { $0.isCalled(name) } ?? team.first { $0.wasCalled(name) } }
    /// The team entry that a maker's app speaks for. Two agents may share a name if different makers run them.
    func index(_ name: String, _ maker: Maker) -> Int? {
        let same = team.indices.filter { team[$0].isCalled(name) }
        return same.first { team[$0].makers.contains { $0.mark == maker.mark } }
            ?? team.indices.first { i in team[i].wasCalled(name) && team[i].makers.contains { $0.mark == maker.mark } }      // a merged card's old name, but only through its own app
            ?? same.first { team[$0].makers.isEmpty } ?? same.first
    }
    /// The name an agent goes by here. It's another one than it says itself when its card was merged.
    func known(_ name: String, _ maker: Maker) -> String { index(name, maker).map { team[$0].name } ?? name }
    /// Whose picture this is, by its file name. "otto-travel.png" is Otto, and of two Ottos the one who does travel.
    public func owner(of file: String) -> Agent? {
        func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let said = words((file as NSString).deletingPathExtension)
        func fit(_ a: Agent) -> Int { words(a.name).count * 100 + words(a.role + " " + a.group).count { w in w.count > 3 && said.contains { $0.count > 3 && w.hasPrefix($0) } } }
        let named = team.filter { a in let n = words(a.name); return !n.isEmpty && n.allSatisfy(said.contains) }
        return named.reduce(nil) { best, a in best.map { fit(a) > fit($0) } ?? true ? a : best }
    }
    /// Adds a card, or replaces the one with the same name and group.
    public func update(_ agent: Agent) {
        if team.contains(where: { $0.id == agent.id }) { change(agent.id) { $0 = agent }; return }
        var new = agent
        new.stableID = UUID() // Even a copy of a deleted card is a new identity.
        team.append(new); ownName(new); save()
    }
    /// Changes one agent as it is right now, so nothing that happened since a card was opened is undone.
    @discardableResult public func change(_ id: Agent.ID, _ edit: (inout Agent) -> Void) -> Agent.ID {
        guard let i = team.firstIndex(where: { $0.id == id }) else { return id }
        let was = team[i], old = was.name; edit(&team[i])
        team[i].stableID = was.stableID
        if team.indices.contains(where: { $0 != i && team[$0].id == team[i].id }) { team[i].name = old; team[i].group = was.group }      // two cards can't be the same one
        // Getting back into the group, or getting the app back, needs a finger again.
        if let d = team[i].developer { let here = team[i].makers.map(\.mark); team[i].developer = team[i].saysDeveloper ? d.filter(here.contains) : nil }
        let now = team[i]
        if now.id != id || now.also != was.also || now.makers != was.makers || now.developer != was.developer {
            fileHours[id] = nil; fileRules[was.stableID, default: 0] += 1
        }
        if now.id != id { endTrump(id); if now.name != old { ownName(now) } }
        if now.name != old {
            working[old] = nil
            for j in jobs.values where j.agent == old { j.stop("\(settings.owner) renamed \(old) to \(now.name).") }
        }
        if now.name != old || now.resting && !was.resting || was.isDeveloper && !now.isDeveloper || !was.powers.isSubset(of: now.powers) || was.apps.contains(where: { !now.apps.contains($0) }) || was.makers.contains(where: { m in !now.makers.contains { $0.mark == m.mark } }) { takeBack(old) }
        save(); return now.id
    }
    /// A card with this name of its own is that agent, so no merged card answers to the name any more.
    private func ownName(_ a: Agent) { for i in team.indices where team[i].id != a.id && team[i].wasCalled(a.name) { team[i].also?.removeAll { a.isCalled($0) } } }
    /// Agents are told apart by name, so two can't share one.
    public func taken(_ name: String, except id: Agent.ID? = nil) -> Bool { team.contains { $0.id != id && $0.isCalled(name) } }
    public func remove(_ agent: Agent) {
        detach(agent); save()
    }
    /// A merge saves the removal and the surviving card together.
    func detach(_ agent: Agent, mergingInto other: Agent? = nil) {
        reads = reads.filter { $0.key.card != agent.stableID && $0.key.card != other?.stableID }
        passes = passes.filter { key, _ in
            !key.hasPrefix(agent.name + " ") && !(other.map { key.hasPrefix($0.name + " ") } ?? false)
        }
        team.removeAll { $0.id == agent.id }; working[agent.name] = nil; endTrump(agent.id); takeBack(agent.name)
        for j in jobs.values where j.agent == agent.name { j.stop("\(settings.owner) removed \(agent.name).") }
    }
    public func change(_ s: Settings) {
        var s = s; s.rememberFolders(home: person)
        let was = settings; settings = s; save()
        if was != s { fileHours.removeAll(); fileRules[nil, default: 0] += 1 }
        let tighter = was.assignments != s.assignments || was.work.contains { !s.work.contains($0) } || s.guarded.contains { !was.guarded.contains($0) } || s.secret.contains { !was.secret.contains($0) } || (s.own ?? []).contains { !(was.own ?? []).contains($0) } || s.noSeeing == true && was.noSeeing != true || s.noPressing == true && was.noPressing != true
        if tighter {
            takeBack(nil)
            for job in jobs.values { job.stop("The rules changed. Start the command again.") }
        }
        if s.address != was.address { onOutside?(true) }
    }
    public func keep(for agent: String) -> Keep { Keep(places(for: agent), agent: agent) }
    /// For Setup: what became of a folder in the lists, and which AI apps can also work without MacBridge.
    public func spot(_ path: String) -> Places.Spot { isDemo ? path.hasSuffix("/Old Rules") ? .gone : path.hasSuffix("/Drafts") ? .shortcut("~/MacBridge/Ideas") : .there : Places.spot(path, home: person) }
    public var asides: [Aside] { isDemo ? [Aside(name: "Codex", can: "Can change its project by itself", how: "In Codex's own settings."), Aside(name: "Claude", can: "Only works in folders you add to a chat", how: nil)] : Aside.all(person) }
    public func places(for agent: String, developer: Bool = false, stableID: UUID? = nil) -> Places {
        let known = team.first { $0.stableID == stableID && $0.isCalled(agent) }
        return Places(settings, agent: agent, home: person, support: folder, developer: developer, stableID: known?.stableID)
    }

    // MARK: The internet

    func reach(_ on: Bool, phones: Bool = false) { if reached != on { reached = on }; if on { takesPhones = phones } }
    /// Lets apps in the cloud ask to connect for a while. Outside that time nobody's request gets through.
    public func expect(_ minutes: Double) { expecting = minutes > 0 ? time.now().addingTimeInterval(minutes * 60) : nil; onOutside?(false) }
    public func remove(_ link: Link) {
        links.removeAll { $0.id == link.id }
        for a in team where a.makers.contains(where: { $0.mark == link.maker.mark }) { change(a.id) { $0.makers.removeAll { $0.mark == link.maker.mark } } }
        save(); onOutside?(false)
    }
    func join(_ app: String, _ host: String, number: String) async -> Link? {
        guard trouble == nil, !shut, let until = expecting, until > time.now(), !app.isEmpty else { return nil }
        guard await ask(app, title: "connect from the internet", quote: number, note: "The page you have open must show the same number. It goes to \(host).", why: "", here: true, lasts: Ask.short) == .yes else { return nil }
        let l = Link(app: app, host: host); links.append(l); expecting = nil; save(); onOutside?(false)
        return l
    }

    // MARK: The gate

    public func setShut(_ on: Bool) {
        guard trouble == nil || on else { return }
        shut = on; jobs.values.forEach { $0.freeze(on) }
        if on { trumps.keys.forEach(endTrump); takeBack(nil) }
        save()
    }

    /// The moment a call was let in. These numbers go up when the gate shuts, and for one agent when it loses something.
    /// Right before a call changes anything they must still be the same. So a yes can't outlive a shut gate, not even one that opened again.
    struct Stamp: Sendable, Equatable { let gate: Int, agent: Int }
    @ObservationIgnored private var shuts = 0
    @ObservationIgnored private var losses: [[UInt8]: Int] = [:]
    func stamp(_ agent: String) -> Stamp { Stamp(gate: shuts, agent: losses[Places.fold(agent)] ?? 0) }
    func still(_ agent: String, _ s: Stamp) throws { if shut || stamp(agent) != s { throw Refusal(refused(.stopped)) } }
    /// Checks and acts in one go. The gate can't shut in between, because shutting it happens on this same actor.
    func commit<T: Sendable>(_ agent: String, _ s: Stamp, _ act: @MainActor @Sendable () throws -> T) throws -> T { try still(agent, s); return try act() }
    /// Whatever waits for a yes is cancelled, for one agent or for everybody, and a yes that wasn't used yet stops counting.
    func takeBack(_ agent: String?) {
        let who = agent.map(Places.fold); if let who { losses[who, default: 0] += 1 } else { shuts += 1 }
        fileHours = fileHours.filter { who != nil && Places.fold($0.value.agent) != who }
        for a in asks + (trump.map { [$0] } ?? []) where who == nil || who == Places.fold(a.agent) { answer(a, .stopped) }
    }
    public func setResting(_ agent: Agent, _ on: Bool) {
        if on { endTrump(agent.id) }
        change(agent.id) { $0.resting = on }
        for j in jobs.values where j.agent == agent.name { j.freeze(on || shut) }
    }

    struct Entry: Sendable { let me: Agent, stamp: Stamp, settings: Settings, developer: Bool }
    /// All that a call needs to begin, in one go.
    func letIn(_ name: String, _ maker: Maker, power: Power?, doing: String) async throws -> Entry {
        let s = stamp(known(name, maker)), me = try await admit(name, maker, power: power); note(me.name, doing: doing)
        return Entry(me: me, stamp: s, settings: settings, developer: isDeveloper(me, from: maker))
    }
    /// And all there is to do at its end. What only looked gets nothing any more when the gate shut meanwhile.
    func finish(_ c: Toolbox.Caller, _ what: String, _ detail: String = "", saw: [String: Files.Version] = [:], touched paths: [String] = [], anyway: Bool = false, job: Job? = nil) throws {
        if let job { jobs[job.id] = nil }; if !anyway { try still(c.name, c.stamp) }
        if reads.count > 5000 { reads = [:] }
        if let id = c.me.stableID { for (p, v) in saw { reads[Read(card: id, path: p)] = v } }
        for p in paths { touched[p] = (c.name, time.now()) }
        done(c.name, what, detail)
    }
    /// Which version of a file an agent has read, and whether a colleague changed it in the last ten minutes.
    func seen(_ agent: Agent, _ path: String) -> (Files.Version?, String?) {
        let t = touched[path].flatMap { $0.agent != agent.name && $0.at > time.now().addingTimeInterval(-600) ? $0 : nil }, m = t.map { Int(time.now().timeIntervalSince($0.at) / 60) } ?? 0
        return (agent.stableID.flatMap { reads[Read(card: $0, path: path)] }, t.map { "\($0.agent) changed this \(m == 0 ? "just now" : "\(m) min ago"). Read it again before you change more." })
    }
    func whoWorks() -> String {
        let now = working.filter { $0.value.last > time.now().addingTimeInterval(-900) }.map { "\($0.key): \($0.value.doing)" }.sorted(), lately = deeds.suffix(25).reversed().map { "\(Keep.stamp("%H:%M", $0.at)) \($0.agent) \($0.what)" }
        return "Working now:\n" + (now.isEmpty ? "nobody" : now.joined(separator: "\n")) + "\n\nLately:\n" + lately.joined(separator: "\n")
    }

    /// Runs before every single call. Throws unless this agent, from this app, may do this now.
    func admit(_ name: String, _ maker: Maker, power: Power?) async throws -> Agent {
        if let trouble { throw Refusal("MacBridge is shut: \(trouble)") }
        if shut { throw Refusal("The gate is shut. \(settings.owner) stopped all agents. Don't retry until told to.") }
        if index(name, maker).map({ team[$0].makers.contains { $0.mark == maker.mark } }) != true {
            let yes = await ask(name, title: "come in", quote: maker.app,
                note: maker.isWeb ? "Over the internet, through the \(maker.app) connection you approved." : maker.mark.hasPrefix("apple:") ? "A script on this Mac, not an app. Any script there could use this name." : maker.signed ? "Made by \(maker.name). Its signature checks out." : "This app isn't signed, so MacBridge can't tell who made it.", why: "", same: "join \(name) \(maker.mark)")
            guard yes == .yes else { throw Refusal(refused(yes)) }
            if let i = index(name, maker) { if !team[i].makers.contains(where: { $0.mark == maker.mark }) { var m = maker; m.last = time.now(); team[i].makers.append(m) } } else {
                var a = Agent(name: name, role: maker.app, group: "Agents", color: Self.colors.first { c in !team.contains { $0.color == c } } ?? "#A366FF")
                var m = maker; m.last = time.now(); a.makers = [m]; team.append(a)
            }
            save()
        }
        let i = index(name, maker)!
        if let m = team[i].makers.firstIndex(where: { $0.mark == maker.mark }), (team[i].makers[m].last ?? .distantPast) < time.now().addingTimeInterval(-3600) { team[i].makers[m].last = time.now(); save() }
        let a = team[i]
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
    func ask(_ agent: String, title: String, quote: String, note: String, why: String, full: String? = nil, fileReview: Ask.FileReview? = nil, plain: String = "", same key: String? = nil, here: Bool = false, lasts: Double = Ask.patience) async -> Ask.Answer {
        guard !shut else { return .stopped }
        let a: Ask, now = stamp(agent)
        if let key, let old = same[key], old.answer == nil, old.full == full ?? quote { a = old } else {
            a = Ask(id: "ask-\(newNumber())", agent: agent, title: title, quote: quote, note: note, why: why, full: full ?? quote, fileReview: fileReview, plain: plain, here: here, lasts: lasts, made: time.now(), until: away ? nil : time.now().addingTimeInterval(lasts))
            asks.append(a); if let key { same[key] = a }
            onAsk?(a); if away { buzz(a) }
            Task { await self.watch(a) }
        }
        if a.answer == nil { await withCheckedContinuation { a.waiting.append($0) } }
        return a.answer == .yes && (shut || stamp(agent) != now) ? .stopped : a.answer ?? .late
    }
    func watch(_ a: Ask) async {
        while a.answer == nil {
            await time.wait(1)
            // Nobody at the Mac answered, so the phone gets a try. Sooner when nobody has touched the Mac since.
            if a.until != nil, !a.buzzed, a.made < time.now().addingTimeInterval(lastTouch() > a.made.addingTimeInterval(1) ? -30 : -8) { buzz(a) }
            if let u = a.until, u < time.now(), a.answer == nil { answer(a, .late) }
        }
    }
    /// A yes comes from the app after Touch ID, or from a phone whose signature was checked.
    public func answer(_ a: Ask, _ say: Ask.Answer) { answer(a, say, phone: false) }
    func answer(_ a: Ask, _ say: Ask.Answer, phone: Bool) {
        guard a.answer == nil, say != .yes || !shut && (a.there ? phone : !(phone && a.here)) else { return }
        a.answer = say; asks.removeAll { $0.id == a.id }; if trump?.id == a.id { trump = nil }; same = same.filter { $0.value.id != a.id }
        a.waiting.forEach { $0.resume() }; a.waiting = []
    }
    private func awayChanged() {
        if away {
            awayFrom = time.now(); backAt = nil
            for a in asks where a.until != nil { a.until = nil; buzz(a) }
        } else { backAt = time.now() }
    }

    // MARK: What happened

    func note(_ agent: String, doing: String) {
        working[agent] = Working(doing: doing, since: working[agent].flatMap { $0.last > time.now().addingTimeInterval(-900) ? $0.since : nil } ?? time.now(), last: time.now())
    }
    func done(_ agent: String, _ what: String, _ detail: String = "") {
        var d = Deed(agent: agent, what: what, detail: detail); d.at = time.now()
        // The same thing again within ten minutes adds to the last line instead of filling the list.
        if let last = deeds.last, last.agent == agent, last.what == what, last.detail == detail, last.at > time.now().addingTimeInterval(-600) { d.count = last.count + 1; d.id = last.id }
        let old = time.now().addingTimeInterval(-86_400); deeds.append(d); if let f = deeds.first, f.at < old { deeds.removeAll { $0.at < old } }
        Files.append(d.json, to: historyFile(d.at))
        onDeed?(d)
    }
    fileprivate func show(_ d: [Deed]) { deeds = d }
    /// For each agent, how many things it finished in each of the last twelve five-minute slots, newest first.
    public func lastHour() -> [String: [Int]] {
        var out: [String: [Int]] = [:]; let now = time.now()
        for d in deeds.reversed() {
            let i = Int(now.timeIntervalSince(d.at) / 300)
            if i > 11 { break }
            if i >= 0 { out[d.agent, default: Array(repeating: 0, count: 12)][i] += 1 }
        }
        return out
    }

    // MARK: Small memories, all forgotten when MacBridge closes

    private struct Read: Hashable { let card: UUID, path: String }
    @ObservationIgnored private var reads: [Read: Files.Version] = [:]
    @ObservationIgnored private var passes: [String: Date] = [:]
    @ObservationIgnored private var turns: [String: (agent: String, until: Date)] = [:]

    func recent(_ any: String...) -> Bool { any.contains { (passes[$0] ?? .distantPast) > time.now() } }
    func allow(_ agent: String, _ app: String, always: Bool) {
        passes["\(agent) \(app)"] = time.now().addingTimeInterval(600)
        if always, let i = team.firstIndex(where: { $0.name == agent && !$0.makers.isEmpty }), !team[i].apps.contains(app) { team[i].apps.append(app); save() }
    }
    /// One agent at a time in each app. The turn ends after 20 quiet seconds.
    func turn(_ agent: String, _ app: String, _ name: String) async throws {
        for _ in 0..<30 {
            guard let t = turns[app], t.agent != agent, t.until > time.now() else { turns[app] = (agent, time.now().addingTimeInterval(20)); return }
            await time.wait(1)
        }
        throw Refusal("\(turns[app]?.agent ?? "Another agent") is using \(name). Do something else and try again in a minute.")
    }

    func newTicket() -> String { "t\(newNumber())" }
    func newNumber() -> Int { number += 1; return number }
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
        for d in deeds { for ago in [-86_400.0, 0] { var y = d; if ago < 0 { y.id = UUID(); y.at = d.at.addingTimeInterval(ago) }; Files.append(y.json, to: historyFile(y.at)) } }      // on paper too, so other days and the search have something
        for (i, n) in names.prefix(3).enumerated() { working[n] = Working(doing: ["Planning tomorrow", "Running the Lighthouse tests", "Reading the plan"][i], since: .now.addingTimeInterval([-2300, -1450, -680][i]), last: .now.addingTimeInterval(Double(-i))) }
    }
    public func pretendOutside() { if isDemo { settings.address = "macbridge.example.com"; settings.own = ["~/MacBridge/Projects/MacBridge"]; settings.guarded = [.init(path: "~/MacBridge/Rules", label: "your rules")]; reach(true, phones: true); phones = [Phone(id: "demo", name: "iPhone", made: .now.addingTimeInterval(-86_400 * 3), passkey: Data(), place: nil)]; links = [("ChatGPT", 9), ("Claude", 6), ("Grok", 2)].map { Link(app: $0.0, host: "", made: .now.addingTimeInterval(-86_400 * $0.1)) } } }
    public func pretendMoved() { if isDemo { settings.work = ["~/MacBridge/{app}/{agent}", "~/MacBridge/Projects", "~/MacBridge/Drafts"]; settings.guarded.append(.init(path: "~/MacBridge/Old Rules", label: "your rules")) } }
    public func pretendDeed(_ n: String) { if isDemo { done(n, "changed a file in Lighthouse"); note(n, doing: ["Saving three files", "Fixing a broken link", "Checking a page in Chrome", "Comparing two screenshots"].randomElement()!) } }
    public func pretendAsk(_ n: String, second: Bool = false, long: Bool = false, plain: Bool = false, away on: Bool = false) {
        guard isDemo else { return }
        away = on
        if plain {
            let c = "cd ~/MacBridge/Projects/Lighthouse && git add -A && git commit -m \"The new front page\" && git push origin main && gh release create v2.4.0 Lighthouse.zip --title 2.4.0 --notes-file notes.md"
            Task { _ = await ask(n, title: "send Lighthouse to GitHub", quote: Plain.clean(c), note: "In ~/MacBridge/Projects/Lighthouse. This runs without the wall.", why: "You asked me to put the new version online.", full: c, plain: Explain.say(c) { $0.hasSuffix("/Lighthouse") } ?? "") }
            return
        }
        if long {
            let c = "cd ~/MacBridge/Projects/Lighthouse\nnpm run build\nnpm test\n\n# put the new version online\nrsync -av --delete dist/ web@lighthouse.example:/srv/lighthouse/\nssh web@lighthouse.example 'systemctl restart lighthouse'\n\ngit tag v2.4.0\ngit push origin main --tags\necho \"Lighthouse 2.4.0 is online\""
            Task { _ = await ask(n, title: "send Lighthouse to GitHub", quote: Plain.clean(c), note: "In ~/MacBridge/Projects/Lighthouse. This runs without the wall.", why: "The tests pass, so it's ready to share.", full: c) }
            return
        }
        Task { _ = second ? await ask(n, title: "delete Old builds for good", quote: "Old builds", note: "214 files, 1.2 GB, inside Lighthouse", why: "These are leftovers from last week.")
            : await ask(n, title: "change your Agents rules", quote: "Ask before you send an email.", note: "One new line in Team.md", why: "You told me this in chat today.") }
    }
}

