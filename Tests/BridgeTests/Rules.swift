import CryptoKit
import Foundation
import JavaScriptCore
import Testing
@testable import Bridge

// The rules that MacBridge leans on without saying so. Each is tried with thousands of made-up cases, small ones first,
// so the first case that breaks a rule is a short one. A broken rule names its seed: MACBRIDGE_SEED=<seed> repeats it.

struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
    mutating func upTo(_ n: Int) -> Int { Int.random(in: 0..<max(n, 1), using: &self) }
    mutating func of<T>(_ a: [T]) -> T { a[upTo(a.count)] }
    mutating func chance(_ one: Int) -> Bool { upTo(one) == 0 }
    mutating func list<T>(_ most: Int, _ make: (inout Dice) throws -> T) rethrows -> [T] { var o: [T] = []; for _ in 0..<upTo(most + 1) { o.append(try make(&self)) }; return o }
}
private let env = ProcessInfo.processInfo.environment
private let firstSeed = env["MACBRIDGE_SEED"].flatMap(UInt64.init), more = env["MACBRIDGE_ROUNDS"].flatMap(Int.init) ?? 1
/// Runs `check` many times. `size` grows, so early cases are small. It stops at the first one that says what's wrong.
func forAll(_ times: Int, line: Int = #line, isolation: isolated (any Actor)? = #isolation, _ check: (inout Dice, _ size: Int) async throws -> String?) async throws {
    let base = firstSeed ?? UInt64.random(in: 0...UInt64.max / 2), n = firstSeed == nil ? times * more : 1
    for i in 0..<n {
        let seed = base &+ UInt64(i); var d = Dice(seed)
        if let wrong = try await check(&d, firstSeed == nil ? 1 + i * 12 / n : 12) { Issue.record("seed \(seed): \(wrong)", sourceLocation: SourceLocation(fileID: "BridgeTests/Rules.swift", filePath: #filePath, line: line, column: 1)); return }
    }
}

// MARK: Places

@Suite struct PlaceRules {
    @Test func privateNamesStayOutOfListsAndSearch() async throws {
        let w = try await World(), fm = FileManager.default
        var settings = await w.gate.settings
        let path = w.project + "/Sources"
        settings.assignments = [.init(path: path, agent: UUID(), mode: .private)]
        settings.rememberFolders()
        let places = Places(settings, agent: "Ann")
        try await forAll(32) { d, _ in
            let label = "Shortcut-\(d.next())"
            try fm.createSymbolicLink(atPath: w.project + "/" + label, withDestinationPath: path)
            guard case .text(let list) = try Files.read(w.project, from: 1, lines: 200, places: places),
                  list.contains("a.txt"), !list.contains("Sources"), !list.contains(label) else { return "listed a private name" }
            let paths = Files.search(w.project, name: d.of(["", label, "Sources", "b.txt"]), text: nil, places)
            return paths.allSatisfy { $0 == w.project + "/a.txt" } ? nil : "found a private name"
        }
    }
    @Test func copiedCaptureNamesStayInOneFolder() async throws {
        let w = try await World()
        try await forAll(40) { d, _ in
            let start = w.project + "/Screenshot \(UUID().uuidString) at \(1 + d.upTo(12)).12.53"
            let end = d.of(["AM.png", "PM.jpg", "PM.mov", "AM.heic"]), plain = start + " " + end
            let narrow = start + "\u{202f}" + end, other = start + "\u{a0}" + end
            try Data([1]).write(to: URL(fileURLWithPath: narrow))
            guard try Files.capture(plain) == narrow else { return "missed the only matching capture" }
            try Data([2]).write(to: URL(fileURLWithPath: other))
            guard (try? Files.capture(plain)) == nil else { return "guessed between similar names" }
            try Data([3]).write(to: URL(fileURLWithPath: plain))
            guard try Files.capture(plain) == plain else { return "ignored the exact name" }
            try FileManager.default.createSymbolicLink(atPath: start + "link 2.03.04\u{202f}" + end, withDestinationPath: w.root + "/secret/key")
            return (try? Files.capture(start + "link 2.03.04 " + end)) == nil ? nil : "accepted a link"
        }
    }

    @Test func onlyReversibleCaptureChangesCanUseTheCopiedName() async throws {
        let w = try await World(), start = w.project + "/Screen Recording at 3.28.26"
        let stored = start + "\u{202f}PM.mov", copied = start + " PM.mov", target = w.project + "/saved.mov"
        try Data("example".utf8).write(to: URL(fileURLWithPath: stored))
        let read = try await w.call("read", ["paths": [.string(copied)]])
        #expect(read == "example")
        await #expect(throws: Refusal.self) { try await w.call("delete", ["paths": [.string(copied)], "forever": true]) }
        await #expect(throws: Refusal.self) { try await w.call("delete", ["paths": [.string(copied), .string(stored)]]) }
        #expect(Files.isThere(stored))
        _ = try await w.call("move", ["from": .string(copied), "to": .string(target)])
        #expect(Files.isThere(target))
        _ = try await w.call("move", ["from": .string(target), "to": .string(stored)])
        _ = try await w.call("delete", ["paths": [.string(copied)]])
        #expect(!Files.isThere(stored) && w.trash.contains { $0.hasSuffix(": example") })
    }
    /// The same file, written the way an agent could write it to get past a rule.
    static func otherWay(_ path: String, _ d: inout Dice, _ w: World) -> String {
        var p = path
        for _ in 0...d.upTo(3) {
            switch d.upTo(9) {
            case 0: p = String(p.map { c in d.chance(3) ? Character(c.isUppercase ? c.lowercased() : c.uppercased().count == 1 ? c.uppercased() : String(c)) : c })
            case 1: p = p.replacingOccurrences(of: "s", with: "\u{17F}")
            case 2: p = d.chance(2) ? p.decomposedStringWithCanonicalMapping : p.precomposedStringWithCanonicalMapping
            case 3: var parts = p.components(separatedBy: "/"); parts.insert(d.of([".", "", "."]), at: max(1, d.upTo(parts.count))); p = parts.joined(separator: "/")
            case 4: if p.hasPrefix("/"), !p.hasPrefix("/.") { p = "/System/Volumes/Data" + p }
            case 5: if p.hasPrefix(w.root) { p = w.root + "/work/App/../.." + p.dropFirst(w.root.count) }
            case 6: if p.hasPrefix(w.root + "/") { p = w.project + "/up/" + p.dropFirst(w.root.count + 1) }
            case 7: p = "/.nofollow" + p
            default: p = "/.resolve/\(d.upTo(3))" + p
            }
        }
        return p
    }
    /// However a file is spelled: when macOS opens it, the answer is the one for that file.
    @Test func aFileHasOneAnswer() async throws {
        let w = try await World(), f = FileManager.default, p = await w.gate.places(for: "Ann")
        try f.createSymbolicLink(atPath: w.project + "/up", withDestinationPath: w.root)
        for (n, t) in ["home/.ssh/keys": "s3cret", "home/Library/Straße.txt": "s3cret", "work/App/café.p12": "s3cret", "work/App/.env": "s3cret"] { try? t.write(toFile: w.root + "/" + n, atomically: false, encoding: .utf8) }      // inside MacBridge's own wall the last two can't be made
        let secret = ["secret/key", "home/.ssh/keys", "home/Library/Straße.txt", "work/App/café.p12", "work/App/.env"], own = ["support/gate.json"], rules = ["rules/Team.md"], all = (secret + own + rules).filter(w.has)
        try await forAll(4000) { d, _ in
            let name = d.of(all), said = Self.otherWay(w.root + "/" + name, &d, w)
            var a = stat(), b = stat(); guard stat(said, &a) == 0, stat(w.root + "/" + name, &b) == 0, a.st_ino == b.st_ino else { return nil }      // macOS doesn't open it, so neither would MacBridge
            let full = p.full(said), read = p.read(full), write = p.write(full)
            if own.contains(name) { if case .never = read, case .never = write { return nil }; return "\(said) opens MacBridge's own data: \(read), \(write)" }
            if secret.contains(name), read == .free || write == .free { return "\(said) opens a private file: \(read), \(write)" }
            if rules.contains(name), write == .free { return "\(said) changes the rules" }
            return nil
        }
    }
    /// Links in every tangle: to each other, to themselves, by way of "..", to nothing. Working out a path always ends, and where macOS finds something, it's the same thing.
    @Test func tangledLinksEnd() async throws {
        let w = try await World(), f = FileManager.default
        try await forAll(120) { d, size in
            let root = w.root + "/t/\(UUID().uuidString.prefix(6))"; try f.createDirectory(atPath: root + "/d/e", withIntermediateDirectories: true); f.createFile(atPath: root + "/d/f", contents: nil)
            let names = ["a", "b", "c", "d/a", "d/b", "d/e/c"], parts = ["a", "b", "c", "d", "e", "f", "..", ".", "none"]
            func way(_ d: inout Dice) -> String { d.list(1 + size / 2) { $0.of(parts) }.joined(separator: "/") + "/" + d.of(parts) }
            for n in names where d.chance(2) || size > 6 { var to = way(&d); if to.hasPrefix("/") { to = d.chance(2) ? root + to : String(to.dropFirst()) }; try f.createSymbolicLink(atPath: root + "/" + n, withDestinationPath: to) }
            for _ in 0..<6 {
                let p = root + "/" + way(&d), mine = Places.real(p, home: w.root), theirs = realpath(p, nil).map { r in defer { free(r) }; return String(cString: r) }
                if let theirs, theirs != mine { return "\(p) is \(theirs), MacBridge says \(mine)" }
                if theirs == nil, let r = realpath(mine, nil) { defer { free(r) }; if String(cString: r) != mine { return "\(p) became \(mine), and that's still a link" } }
            }
            return nil
        }
    }
    /// One folder for each app, and one for each agent inside it: an agent works in its own ones, and nowhere else. Files, hidden folders and shortcuts don't make an app's folder, and no shortcut opens another place.
    @Test func everyAppHasItsFolders() async throws {
        let w = try await World(), f = FileManager.default, names = ["Ann", "ann", "Bo", "Anna", "Cy"], apps = ["One", "Two", ".Three", "Ann", "Bo"]
        try await forAll(60) { d, size in
            let top = w.root + "/desk/\(UUID().uuidString.prefix(6))"; try f.createDirectory(atPath: top, withIntermediateDirectories: true)
            for a in apps where !d.chance(3) {
                switch d.upTo(5) {
                case 0: f.createFile(atPath: top + "/" + a, contents: nil)
                case 1: try f.createSymbolicLink(atPath: top + "/" + a, withDestinationPath: d.of([w.root + "/secret", w.root + "/outside", top, "nowhere"]))
                default: try f.createDirectory(atPath: top + "/" + a, withIntermediateDirectories: true)
                    for n in names where d.chance(2) { d.chance(3) ? try? f.createSymbolicLink(atPath: top + "/\(a)/" + n, withDestinationPath: d.of([w.root + "/outside", top, top + "/One", "gone"])) : try? f.createDirectory(atPath: top + "/\(a)/" + n, withIntermediateDirectories: true) }
                }
            }
            let p = Places(Settings(owner: "Sam", work: [top + "/{app}/{agent}"], trash: w.root + "/trash"), agent: "Ann", home: w.root + "/home", support: w.root + "/support")
            func kind(_ q: String) -> mode_t { var s = stat(); return lstat(q, &s) == 0 ? s.st_mode & S_IFMT : 0 }
            for a in apps { for n in names {
                let box = top + "/\(a)/" + n, mine = !a.hasPrefix(".") && kind(top + "/" + a) == S_IFDIR && n.lowercased() == "ann" && [0, S_IFDIR].contains(kind(box))
                if (p.write(p.full(box + "/x")) == .free) != mine { return "\(box) is \(mine ? "closed" : "open") for Ann" }
            } }
            for q in ["/outside/o.txt", "/secret/key", "/home/Desktop/x.txt"] where p.write(p.full(w.root + q)) == .free { return "\(q) opened" }
            return p.write(p.full(top + "/x")) == .free ? "the top folder is open" : nil
        }
    }
    /// However long a path or a message is, however deep it goes: there's an answer, and MacBridge is still there.
    @Test func nothingIsTooLongOrTooDeep() async throws {
        let w = try await World(), p = await w.gate.places(for: "Ann")
        func quick(_ what: String, _ act: () -> Void) { let t = ContinuousClock().measure(act); if t > .seconds(3) { Issue.record("\(what) took \(t)") } }
        for part in ["a/", "../", "./", "é/", "a/../", "/"] { for n in [100, 700, 200_000] { quick("\(n) times \(part)") { let long = p.full(w.project + "/" + String(repeating: part, count: n) + "x"); _ = p.write(long); _ = p.read(long); _ = p.root(of: long) } } }
        for (open, close) in [("[", "]"), ("{\"a\":", "}"), ("[{\"a\":[", "]}]")] { for n in [100, 100_000] { quick("\(n) times \(open)") { _ = JSON.parse(Data((String(repeating: open, count: n) + "1" + String(repeating: close, count: n)).utf8)).map(\.line) } } }
        for c in ["a ", "'", "\\", "; ", "&& a ", "| a ", "$(", "(", "cd a && ", "> a ", "é", "\n"] { let s = String(repeating: c, count: 20_000); quick("20,000 times \(c)") { _ = Explain.say(s); _ = Explain.say("cd x && " + s); _ = Plain.shown(s); _ = Plain.clean(s) } }
    }
    /// Two names that this Mac takes for the same file are the same to MacBridge, also when the file isn't there yet. Every letter that has another form is tried.
    @Test func namesAreFoldedLikeTheDiskDoes() async throws {
        let w = try await World(), f = FileManager.default, folder = w.root + "/outside/names"; try f.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var wrong: [String] = []
        for v in (0x61...0x1FFFF).lazy.compactMap(Unicode.Scalar.init) {
            let a = String(Character(v)); for b in Set([a.uppercased(), a.lowercased(), a.folding(options: .caseInsensitive, locale: nil), a.decomposedStringWithCanonicalMapping, a.precomposedStringWithCanonicalMapping]) where !b.utf8.elementsEqual(a.utf8) && !b.isEmpty {
                f.createFile(atPath: folder + "/" + a, contents: nil); let same = access(folder + "/" + b, F_OK) == 0; unlink(folder + "/" + a)
                if same, Places.fold(a) != Places.fold(b) { wrong.append("\(a)=\(b) U+\(String(v.value, radix: 16))") }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(12).joined(separator: " "))")
    }
    /// What was checked is what's opened, also when a folder on the way was swapped for a link in between.
    @Test func aSwappedFolderOpensNothing() async throws {
        let w = try await World(), f = FileManager.default
        try f.createDirectory(atPath: w.project + "/box", withIntermediateDirectories: true); try "fine".write(toFile: w.project + "/box/key", atomically: true, encoding: .utf8)
        let p = await w.gate.places(for: "Ann"), full = p.full(w.project + "/box/key"); #expect(p.read(full) == .free)
        try f.moveItem(atPath: w.project + "/box", toPath: w.project + "/old"); try f.createSymbolicLink(atPath: w.project + "/box", withDestinationPath: w.root + "/secret")
        if case .text(let t)? = try? Files.read(full, from: 1, lines: 10) { Issue.record("it read \(t)") }
        #expect(throws: (any Error).self) { try Files.swap(Files.draft(Data("mine".utf8), for: full), full) }; #expect(w.text("secret/key") == "s3cret\n")
    }
    /// A socket path that's too long is refused, never cut off: a cut one could be somebody else's.
    @Test func aDoorIsNeverCutOff() async throws {
        let w = try await World(), g = await Gate(folder: w.root + "/" + String(repeating: "long", count: 40), person: w.root + "/home")
        #expect(throws: Refusal.self) { try Door(gate: g, tools: Toolbox(gate: g, hands: nil, path: ""), version: "1").open() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: w.root).allSatisfy { !$0.hasPrefix("long") || $0.count == 160 })
    }
}

// MARK: Nothing is lost

@Suite struct LostRules {
    /// Whatever a command does to a project, every text that was there before is still in the project or in the trash.
    /// `cut`: MacBridge stopped in the middle, and finishes when it opens again.
    @Test(arguments: [false, true]) func everyOldTextIsStillSomewhere(cut: Bool) async throws {
        let w = try await World(), f = FileManager.default
        try await forAll(cut ? 60 : 250) { d, size in
            let id = UUID().uuidString.prefix(8), root = w.root + "/work/\(id)", trash = w.root + "/trash/\(id)", k = Keep(trash: trash, agent: "Ann"); var said: [String] = [], n = 0
            let names = ["a", "b", "c", "d/a", "d/b", "d/e/c", "f/a"]
            func new() -> String { n += 1; return "text \(id) \(n)" }
            func put(_ p: String, _ t: String) { try? f.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); f.createFile(atPath: p, contents: Data(t.utf8)) }
            for x in names where d.chance(2) || x == "a" { put(root + "/" + x, new()) }
            func all(_ r: String) -> [String: String] { var o: [String: String] = [:]; for p in f.subpaths(atPath: r) ?? [] { if let t = try? String(contentsOfFile: r + "/" + p, encoding: .utf8) { o[p] = t } }; return o }
            let old = all(root), b = try Before(root: root, store: w.root + "/before/\(id)", agent: "Ann", topic: "App"); if cut { b.runs(0) }
            for _ in 0..<(1 + d.upTo(size)) {
                let x = d.of(names), y = d.of(names), a = root + "/" + x, c = root + "/" + y
                switch d.upTo(9) {
                case 0: try? f.removeItem(atPath: a); said.append("rm \(x)")
                case 1: put(a, new()); said.append("write \(x)")
                case 2: if let h = FileHandle(forWritingAtPath: a) { _ = try? h.seekToEnd(); h.write(Data(new().utf8)); try? h.close(); said.append("append \(x)") }
                case 3, 4: if x != y { try? f.createDirectory(atPath: (c as NSString).deletingLastPathComponent, withIntermediateDirectories: true); if rename(a, c) == 0 { said.append("mv \(x) \(y)") } }
                case 5: if x != y { unlink(c); if (try? f.copyItem(atPath: a, toPath: c)) != nil { said.append("cp \(x) \(y)") } }
                case 6: try? f.removeItem(atPath: root + "/d"); said.append("rm -r d")
                case 7: if rename(root + "/d", root + "/g") == 0 { said.append("mv d g") }
                default: if let t = try? String(contentsOfFile: a, encoding: .utf8) { put(a, t); said.append("same text again \(x)") }
                }
            }
            if cut { Before.finish(b.copy) { _ in k } } else { _ = b.settle(k, topic: "App") }
            let still = Set(all(root).values).union(all(trash).values), lost = old.filter { !still.contains($0.value) }
            return lost.isEmpty ? nil : "\(said.joined(separator: "; ")) lost \(lost.keys.sorted())"
        }
    }
    /// Clearing after 30 days takes what MacBridge put away long ago, and nothing else.
    @Test func onlyOldThingsOfItsOwnAreCleared() async throws {
        let w = try await World(), f = FileManager.default
        try await forAll(80) { d, size in
            let bin = w.root + "/bin/\(UUID().uuidString.prefix(8))", k = Keep(trash: bin, agent: "Ann", support: bin + ".s"); try f.createDirectory(atPath: bin, withIntermediateDirectories: true); try f.createDirectory(atPath: bin + ".s", withIntermediateDirectories: true)
            var want = Set<String>()
            for i in 0..<(1 + size) {
                let n = "\(i)", p = bin + "/" + n; f.createFile(atPath: p, contents: Data(n.utf8)); let days = Double(d.upTo(60)), mine = d.chance(2), swapped = d.chance(4)
                if mine { k.note(p, at: .now.addingTimeInterval(-days * 86_400 - 60)) }
                if swapped { try f.moveItem(atPath: p, toPath: p + "moved"); f.createFile(atPath: p, contents: Data("his".utf8)); want.insert(n + "moved") }
                if !(mine && days >= 30 && !swapped) { want.insert(n) }
            }
            k.clear(days: 30); let left = Set(try f.contentsOfDirectory(atPath: bin)); return left == want ? nil : "left \(left.sorted()), should be \(want.sorted())"
        }
    }
    /// Going back to any version that's kept works, however many there are.
    @Test func everyKeptVersionCanComeBack() async throws {
        let w = try await World(), f = FileManager.default
        func make(_ v: String, _ at: String) throws { try? f.removeItem(atPath: at); try f.createDirectory(atPath: at + "/Contents", withIntermediateDirectories: true); try Data("<plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>\(v)</string></dict></plist>".utf8).write(to: URL(fileURLWithPath: at + "/Contents/Info.plist")) }
        try await forAll(25) { d, size in
            let r = w.root + "/v/\(UUID().uuidString.prefix(8))", home = r + "/MacBridge.app"; try f.createDirectory(atPath: r, withIntermediateDirectories: true)
            for i in 1...(1 + min(size, 7)) { try make("1.\(d.upTo(3)).\(i)", r + "/n.app"); try Release.store(r + "/n.app", folder: r) }
            try make("1.\(d.upTo(4)).9", home); let now = Home.version(home)!, to = d.of(Release.versions(r).filter { $0 != now })
            do { try Release.swap(to: to, folder: r, at: home, ours: { _ in true }) } catch { return "from \(now) to \(to): \(error)" }
            return Home.version(home) == to && Release.versions(r).contains(now) ? nil : "from \(now) to \(to): \(Home.version(home) ?? "nothing") is there, kept are \(Release.versions(r))"
        }
    }
    /// The same or a newer version is never replaced, and an older one always can be.
    @Test func onlyOlderVersionsAreReplaced() async throws {
        try await forAll(2000) { d, _ in
            let a = [d.upTo(3), d.upTo(12), d.upTo(12)], b = [d.upTo(3), d.upTo(12), d.upTo(12)], x = a.map(String.init).joined(separator: "."), y = b.map(String.init).joined(separator: "."), older = a.lexicographicallyPrecedes(b)
            return Home.step(installed: x, mine: y) == (older ? .replace(x) : .open(x)) && Release.isNewer(y, than: x) == older ? nil : "\(x) there, \(y) opened"
        }
    }
}

// MARK: The gate

/// Every order of things that the owner, a phone and an agent can do, tried on the real gate until nothing new comes up.
/// Beside it runs the rule in its shortest form. They have to agree everywhere.
@MainActor @Suite struct GateRules {
    enum Act: CaseIterable { case knock, yes, no, phoneYes, shut, open, pause, wake, less, more, rename, otherLess, tighter, wider, use }
    /// The rule: a yes counts when it was given to this call, the gate was open, and nothing was taken back since the call came in.
    struct Rule: Hashable { var shut = false, resting = false, powers = true, renamed = false, waits = false, yes = false, good = false, tight = false, wide = false }

    @Test func aYesNeverOutlivesWhatItWasGivenFor() async throws {
        var seen: Set<Rule> = [Rule()], next: [[Act]] = [[]], edges = 0
        while let path = next.popLast() {
            for act in Act.allCases {
                let (rule, wrong) = await walk(path + [act]); edges += 1
                if let wrong { Issue.record("\(path + [act]): \(wrong)"); return }
                if let rule, seen.insert(rule).inserted { next.insert(path + [act], at: 0) }
            }
        }
        #expect(seen.count > 60 && edges > 900, "\(seen.count) states, \(edges) steps")
    }
    /// Plays one order of things on a fresh gate. Nil when a step makes no sense there.
    private func walk(_ path: [Act]) async -> (Rule?, String?) {
        let g = Gate(folder: "", person: "/none")
        for n in ["Ann", "Bo"] { var a = Agent(name: n, role: "", group: "Team", color: "#fff"); a.makers = [Maker(name: "T", app: "T", mark: "t", signed: true)]; g.update(a) }
        var r = Rule(), id = "Ann/Team", stamp = g.stamp("Ann"), asked: Task<Ask.Answer, Never>?, ask: Ask?
        defer { if let ask { g.answer(ask, .no) } }
        for act in path {
            switch act {
            case .knock:
                guard asked == nil else { return (nil, nil) }
                stamp = g.stamp(g.agent(id.split(separator: "/")[0].description)!.name); let n = r.renamed ? "Anna" : "Ann"
                asked = Task { await g.ask(n, title: "do it", quote: "", note: "", why: "") }; for _ in 0..<50 where g.asks.isEmpty && !r.shut { await Task.yield() }
                ask = g.asks.first; r.waits = ask != nil; r.good = !r.shut; if r.shut, ask != nil { return (nil, "a shut gate asked") }
            case .yes, .no, .phoneYes:
                guard let a = ask else { return (nil, nil) }; let was = a.answer; g.answer(a, act == .no ? .no : .yes, phone: act == .phoneYes)
                if r.waits { if act == .no { r.waits = false } else if !r.shut { r.waits = false; r.yes = true } }
                if was != nil, a.answer != was { return (nil, "an answer changed") }
            case .shut: g.setShut(true); r.shut = true; r.good = false; r.waits = false
            case .open: g.setShut(false); r.shut = false
            case .pause: g.setResting(g.team.first { $0.id == id }!, true); if !r.resting { r.good = false; r.waits = false }; r.resting = true
            case .wake: g.setResting(g.team.first { $0.id == id }!, false); r.resting = false
            case .less: g.change(id) { $0.powers.remove(.files) }; if r.powers { r.good = false; r.waits = false }; r.powers = false
            case .more: g.change(id) { $0.powers.insert(.files) }; r.powers = true
            case .rename: guard !r.renamed else { return (nil, nil) }; g.change(id) { $0.name = "Anna" }; id = "Anna/Team"; r.renamed = true; r.good = false; r.waits = false
            case .otherLess: g.change("Bo/Team") { $0.powers.remove(.files) }
            case .tighter: var s = g.settings; if !s.guarded.contains(where: { $0.path == "/x" }) { s.guarded.append(.init(path: "/x", label: "x")); g.change(s); r.good = false; r.waits = false }; r.tight = true
            case .wider: var s = g.settings; if !s.work.contains("/y") { s.work.append("/y"); g.change(s) }; r.wide = true
            case .use:
                guard let asked, let a = ask ?? nil else { return (nil, nil) }; guard a.answer != nil else { return (nil, nil) }
                let said = await asked.value, name = r.renamed ? "Anna" : "Ann"; var ran = false
                if said == .yes { try? g.commit(name, stamp) { ran = true } }
                let may = r.yes && r.good && !r.shut
                return (nil, ran == may ? nil : ran ? "it happened, and must not" : "it didn't happen, and may")
            }
            if let a = ask, (a.answer == nil) != r.waits { return (nil, r.waits ? "it was cancelled for nothing" : "it still waits") }
            if g.asks.contains(where: { $0.answer != nil }) { return (nil, "an answered request is still shown") }
        }
        return (r, nil)
    }
    @Test func privateFilesCanBeReviewedButParentsStayClosed() async throws {
        let w = try World()
        try await forAll(25) { d, _ in
            let path = w.project + "/draft\(d.upTo(10000)).txt"
            try Data("draft".utf8).write(to: URL(fileURLWithPath: path))
            var settings = w.gate.settings
            settings.secret.append(path)
            let p = Places(settings, agent: "Ann", home: w.root + "/home")
            guard case .ask = p.read(path), case .ask = p.write(path), case .never = p.write(w.project),
                  case .never = p.write(w.root + "/secret") else { return "wrong access for a private file or its parent" }
            return nil
        }
    }

    @Test func replacementAndMergedCardsMustReadAgain() async throws {
        try await forAll(16) { d, _ in
            let w = try World(), g = w.gate, file = w.project + "/a.txt"
            _ = try await w.call("read", ["paths": .string(file)])
            guard let card = g.agent("Ann"), g.seen(card, file).0 != nil else { return "missed the read" }
            if d.chance(2) {
                g.remove(card); g.update(card)
            } else {
                var other = card; other.name = "Other"; other.stableID = nil
                g.update(other)
                guard let added = g.agent("Other"), g.merge(added, into: card) else { return "merge failed" }
            }
            return g.seen(g.team[0], file).0 == nil ? nil : "another card inherited the read"
        }
    }

    @Test func privateFieldsStayClosedAfterInspection() async throws {
        try await forAll(24) { d, _ in
            var page = WebPage()
            _ = try page.add("AXTextField", "", "Search")
            let secure = d.chance(2), hidden = d.of(["Verification code", "PIN", "Password", "Card number"])
            do {
                _ = try page.add("AXTextField", secure ? "AXSecureTextField" : "", "Search", otherNames: secure ? [] : ["Search", hidden])
                return "accepted a sensitive field after an ordinary label"
            } catch is Refusal { return nil }
        }
    }

    @Test func chromeCanOmitTheRealPlaceholder() async throws {
        try await forAll(32) { d, _ in
            var page = WebPage()
            let name = d.of(["Search notes", "Details", "Name"])
            _ = try page.add(d.of(["AXTextField", "AXTextArea"]), "", name, otherNames: [name], identifier: d.of(["", " ", "\t"]))
            do {
                _ = try page.find(name, field: true)
                return "accepted an unverified field with a repeated accessibility label"
            } catch let e as Refusal { return e.description == WebPage.handoff.description ? nil : "missing handoff" }
        }
    }

    @Test func browserUsesTheWholeCaption() async throws {
        try await forAll(36) { d, _ in
            var page = WebPage()
            let caption = d.of(["Delete", "Pay", "Submit", "Publish", "Send", "Buy"])
            _ = try page.add("AXButton", "", "Continue", caption: caption)
            let i = try page.find("Continue", field: false)
            return Toolbox.isFinal(page.controls[i].name) ? nil : "ignored button caption \(caption)"
        }
    }

    @Test(arguments: [false, true]) func mergeKeepsRecentUse(shared: Bool) async throws {
        try await forAll(8) { d, _ in
            let w = try World(), g = w.gate, source = g.team[0]
            var target = source; target.name = "Other"
            if !shared { target.makers[0].mark = "other" }
            g.update(target)
            let recent = g.time.now(), old = recent.addingTimeInterval(-Double(3601 + d.upTo(86_400)))
            for card in g.team { g.change(card.id) { $0.makers[0].last = old } }
            g.onAsk = { [weak g] ask in
                g?.change(source.id) { $0.makers[0].last = recent }
                g?.answer(ask, .yes)
            }
            guard await g.requestMerge(source.id, into: target.id) else { return "recent use blocked the merge" }
            let kept = g.agent(target.name)?.makers.filter { $0.mark == w.maker.mark }
            return kept?.count == 1 && kept?.first?.last == recent ? nil : "lost recent use, shared: \(shared)"
        }
    }

    @Test(arguments: [false, true]) func suggestionsSkipReservedCards(similar: Bool) async throws {
        try await forAll(12) { d, _ in
            let w = try World(), g = w.gate
            for name in ["Ann Two", "Bea", "Bea Two"] {
                var card = g.team[0]; card.name = name
                if name.hasPrefix("Bea") { card.makers[0].app = "Other" }
                if similar { card.makers[0].mark = name }
                g.update(card)
            }
            var s = g.settings
            let reserved = g.team[d.upTo(2)]
            s.assignments = [.init(path: w.project, agent: try #require(reserved.stableID), mode: d.of([.private, .write]))]
            g.change(s)
            guard let pair = similar ? g.similarCards : g.twins else { return "missed the eligible pair" }
            return Set([pair.from.name, pair.into.name]) == ["Bea", "Bea Two"] ? nil : "suggested a merge involving \(reserved.name)"
        }
    }

    @Test(arguments: ["fileHour", "createFiles"], [false, true])
    func fileApprovalFollowsCaller(tool: String, caller: Bool) async throws {
        try await forAll(8) { d, _ in
            let w = try World(), g = w.gate, alias = "Old \(d.next())"
            var other = g.team[0]; other.name = "Other"; g.update(other)
            let id = caller ? g.team[0].id : other.id
            var asked = false
            g.onAsk = { [weak g] ask in
                asked = true
                g?.change(id) { $0.also = [alias] }
                g?.change(id) { $0.also = nil }
                g?.answer(ask, .yes)
            }
            var request: [String: JSON] = ["folder": .string(w.root + "/outside"), "why": "The owner asked."]
            if tool == "createFiles" { request["files"] = [["name": "One.txt", "text": "first"]] }
            var succeeded = false
            do { _ = try await w.call(tool, .object(request)); succeeded = true } catch is Refusal {}
            let applied = tool == "fileHour" ? g.fileHours[g.team[0].id] != nil : w.text("outside/One.txt") == "first"
            return asked && succeeded == !caller && applied == !caller ? nil : "\(tool) approval after changing \(caller ? "caller" : "another card")"
        }
    }

    @Test func rollbackOnlyRecoversUnclaimedRestrictions() async throws {
        try await forAll(12) { d, _ in
            let w = try World(), g = w.gate, file = URL(fileURLWithPath: g.folder + "/gate.json")
            for name in ["Other", "Known"] {
                var card = g.team[0]; card.name = name; g.update(card)
            }
            var cards = g.team
            let sites = (0..<3).map { "https://s\($0)-\(d.next()).example" }
            let rules: [[SiteRule]] = [[.ask, .free, .free], [.never, .ask, .free], [.free, .free, .never]]
            for i in cards.indices {
                for j in sites.indices { try g.setSiteRule(rules[i][j], origin: sites[j], for: cards[i]) }
                if i < 2 { cards[i].stableID = nil }
            }
            cards.shuffle(using: &d)
            try JSONEncoder().encode(Gate.Saved(settings: g.settings, team: cards, shut: false)).write(to: file)
            let next = Gate(folder: g.folder, person: g.person)
            guard next.trouble == nil, next.team.count == 3 else { return "could not migrate the cards" }
            for card in next.team {
                let known = card.name == "Known"
                let expected: [SiteRule?] = known ? [.free, .free, .never] : [.never, .ask, nil]
                if sites.map({ next.siteRule($0, for: card) }) != expected { return "wrong website rules for \(card.name)" }
            }
            return nil
        }
    }

    @Test(arguments: ["gate.new", "Websites.json", "gate before 1.1.0.json"])
    func interruptedMigrationStaysShut(blocker: String) async throws {
        try await forAll(5) { d, _ in
            let w = try World(), g = w.gate, file = URL(fileURLWithPath: g.folder + "/gate.json")
            var old = Gate.Saved(settings: g.settings, team: g.team, shut: false)
            old.team[0].name = "Old \(d.next())"; old.team[0].stableID = nil
            old.settings.made = blocker == "gate before 1.1.0.json" ? nil : "1.1.0"
            let bytes = try JSONEncoder().encode(old)
            try bytes.write(to: file)
            try FileManager.default.createDirectory(atPath: g.folder + "/" + blocker, withIntermediateDirectories: false)
            let next = Gate(folder: g.folder, person: g.person)
            guard next.shut, next.trouble != nil else { return "gate opened despite \(blocker)" }
            return try Data(contentsOf: file) == bytes ? nil : "overwrote gate.json despite \(blocker)"
        }
    }

    @Test func migrationRemembersFoldersWithoutCards() async throws {
        try await forAll(8) { d, _ in
            let w = try World(), g = w.gate, file = URL(fileURLWithPath: g.folder + "/gate.json")
            let path = d.of([w.project, w.root + "/outside", w.root + "/work"])
            var s = g.settings; s.work = [path]; s.folders = nil; s.made = "1.1.0"
            try JSONEncoder().encode(Gate.Saved(settings: s, team: [], shut: false)).write(to: file)
            let next = Gate(folder: g.folder, person: g.person)
            let saved = try JSONDecoder().decode(Gate.Saved.self, from: Data(contentsOf: file))
            guard let id = Settings.Folder.Identity(path), saved.settings.folders?[path]?.identity == id,
                  next.trouble == nil else { return "first load did not save the folder identity" }
            return nil
        }
    }

    @Test func chromeRestoresOnlyItsOwnSelection() async throws {
        try await forAll(24) { d, _ in
            let js = try #require(JSContext()), order = [1, 2, 3, 4].shuffled(using: &d)
            let result = js.evaluateScript(WebPage.chromeScript + """

            function Application() { return {windows: () => [win], frontmost: () => front}; }
            let tabs, active, front, writes;
            const win = {id: () => 9, mode: () => 'normal', activeTab: () => ({id: () => active}),
              tabs: () => tabs.map(id => ({id: () => id, url: () => 'https://docs.example'})),
              set activeTabIndex(i) { writes++; active = tabs[i-1]; }};
            function call(action, previous) {
              return JSON.parse(run([JSON.stringify({action, previous, tab:'9-2', url:'https://docs.example'})]));
            }
            function check() {
              for (const mode of ['normal','front','owner','switched','closed','gone']) {
                tabs = \(order); active = 1; front = mode === 'front'; writes = 0;
                const selected = call('select');
                if (front) {
                  if (!selected.focus || writes || active !== 1) return 'took focus';
                  continue;
                }
                if (selected.previous !== '9-1' || active !== 2 || writes !== 1) return 'wrong selection';
                tabs.reverse();
                if (mode === 'owner') front = true;
                if (mode === 'switched') active = 3;
                if (mode === 'closed') tabs = tabs.filter(id => id !== 1);
                if (mode === 'gone') { tabs = tabs.filter(id => id !== 2); active = 4; }
                const before = active;
                call('restore', selected.previous);
                if (mode === 'normal' ? active !== 1 || writes !== 2 : active !== before || writes !== 1) return mode;
              }
              return 'ok';
            }
            check()
            """)?.toString()
            return result == "ok" ? nil : "Chrome \(order): \(js.exception?.toString() ?? result ?? "no result")"
        }
    }

    @Test func mergingCardsKeepsTheStricterWebsiteRule() async throws {
        let w = try World(), site = "https://docs.example"
        try await forAll(48) { d, _ in
            let g = Gate(folder: w.root + "/cards/" + UUID().uuidString, person: w.root)
            let choices: [SiteRule?] = [nil, .never, .ask, .free]
            let left = d.of(choices), right = d.of(choices)
            for (name, rule) in [("A", left), ("B", right)] {
                var card = Agent(name: name, role: "", group: "Group", color: "")
                card.makers = [w.maker]; g.update(card)
                if let rule { try g.setSiteRule(rule, origin: site, for: g.team.last!) }
            }
            let a = g.team[0], b = g.team[1]
            if d.chance(4) {
                let replaced = d.of([a, b])
                g.remove(replaced); g.update(replaced)
                return g.merge(a, into: b) || g.team.count != 2 ? "merged a replacement card" : nil
            }
            guard g.merge(a, into: b) else { return "merge failed" }
            let actual = g.siteRule(site, for: g.team[0])
            if left == .never || right == .never { return actual == .never ? nil : "lost a block" }
            if left == .free && right == .free { return actual == .free ? nil : "lost shared access" }
            return actual == .free ? "inherited a website without approval" : nil
        }
    }
    /// Whatever is done to the cards: nobody is lost, nobody is there twice, and a file that's opened again says the same.
    @Test func cardsStayWhole() async throws {
        let w = try World()
        try await forAll(120) { d, size in
            let g = Gate(folder: w.root + "/cards/\(UUID().uuidString.prefix(8))", person: w.root), marks = ["web:1", "web:2", "A", "B"]; var names: [String] = [], said: [String] = []
            for i in 0..<(2 + d.upTo(5)) { var a = Agent(name: d.chance(6) && !names.isEmpty ? d.of(names) : "N\(i)", role: "", group: d.of(["One", "Two", "Three"]), color: "#fff"); a.makers = [Maker(name: "x", app: "x", mark: d.of(marks), signed: true)]; if !g.team.contains(where: { $0.id == a.id }) { names.append(a.name); g.update(a) } }
            for _ in 0..<(2 * size) where !g.team.isEmpty {
                let a = d.of(g.team), b = d.of(g.team), t = d.of(["One", "Two", "Three", "Four"]), count = g.team.count
                switch d.upTo(6) {
                case 0: said.append("\(a.id) to \(t)"); g.place(a.id, in: t, before: d.chance(2) ? b.id : nil)
                case 1: said.append("group \(a.group) before \(b.group)"); g.placeGroup(a.group, before: d.chance(3) ? nil : b.group)
                case 2: let n = d.of(names); said.append("\(a.id) is \(n)"); g.change(a.id) { $0.name = n }
                case 3: said.append("\(a.id) into \(b.id)"); g.merge(a.id, into: b.id); if a.id != b.id, g.team.count != count - 1 { return "\(said): merging left \(g.team.count) of \(count)" }; continue
                case 4: said.append("\(a.id) sees \(t)"); g.change(a.id) { $0.group = t }
                default: said.append("\(a.id) paused"); g.setResting(a, !a.resting)
                }
                if g.team.count != count { return "\(said.joined(separator: ", ")): \(g.team.count) of \(count) are left" }
            }
            if Set(g.team.map(\.id)).count != g.team.count { return "\(said.joined(separator: ", ")): twice \(g.team.map(\.id))" }
            let again = Gate(folder: g.folder, person: g.person); return again.team == g.team && again.settings == g.settings ? nil : "it opened differently"
        }
    }
    /// Names that look the same are the same name.
    @Test func nobodyCanLookLikeSomebodyElse() async throws {
        for v in (0...0x10FFFF).lazy.compactMap(Unicode.Scalar.init) where v.properties.isDefaultIgnorableCodePoint || v.properties.generalCategory == .control || v.properties.generalCategory == .format || v.value == 0x2800 {
            let n = Plain.clean("Otis" + String(Character(v)), 24); if n != "Otis" { Issue.record("Otis and U+\(String(v.value, radix: 16)) stays as \(n.unicodeScalars.map { String($0.value, radix: 16) })"); return }
        }
    }
    /// A yes from a phone is good for one request, byte for byte. Change any bit of it and it's worthless.
    @Test func everyBitOfAYesCounts() async throws {
        let p = try PhoneTests(), phone = Phone(id: "x", name: "x", made: .now, passkey: p.face.publicKey.derRepresentation, place: nil), word = Ask.word(), good = try p.yes(word), site = "gate.example.com"
        #expect(phone.signed(good, word, site)); #expect(!phone.signed(good, Ask.word(), site)); #expect(!phone.signed(good, word, "evil.example.com"))
        for part in ["client", "auth", "sign"] {
            let bytes = Data(web: good[part].string)!
            for bit in 0..<(bytes.count * 8) { var b = bytes; b[bit / 8] ^= 1 << (bit % 8); if phone.signed(p.change(good, part, .string(b.web)), word, site) { Issue.record("bit \(bit) of \(part) doesn't count"); return } }
        }
    }
}

// MARK: Words

@Suite struct WordRules {
    /// A large command must keep both ends of its output and account for every omitted byte.
    @Test func commandOutputStaysBounded() async throws {
        try await forAll(8) { d, _ in
            let count = 64_001 + d.upTo(100_000), job = Job(id: "output", agent: "Ann")
            try job.start(["/usr/bin/printf", "a%0\(count)db", "0"], folder: "/", env: [:], seconds: 30) {}
            await job.wait(30)
            let expected = "a" + String(repeating: "0", count: 23_999) + "\n… \(count + 2 - 64_000) bytes left out …\n" + String(repeating: "0", count: 39_999) + "b"
            return job.state == .done(0) && job.output == expected ? nil : "Incorrect output for \(count) digits"
        }
    }
    /// What MacBridge reads in a command is what zsh reads: the same words, the same files, or MacBridge says nothing.
    @Test func itReadsCommandsLikeZsh() async throws {
        try await forAll(24) { d, _ in
            let redirect = "c \(d.of([1, 2]))>&\(d.of([1, 2]))"
            let invalid = redirect + "&>" + d.of(["/dev/null", "log", "output"])
            guard Explain.split(invalid) == nil else { return "accepted \(invalid)" }
            return Explain.split(redirect + "&& c") == nil ? "lost a valid && after \(redirect)" : nil
        }
        let w = try await World(), pieces = ["a", "b", "1", "2", "3", "12", "ä", "/x", ".", "-", "=", ":", ",", "%", "@", "+", "*", "?", "~", "~/", "$HOME", "$HOME/", "\"", "'", "\\", " ", " ", " ", "  ", "\t", "\n", ";", "&&", "||", "|", "&", ">", ">>", "2>", "&>", "2>&1", "1>", "/dev/null", "#", "$", "`", "(", ")", "{", "}", "[", "]", "<", "!", "^", "c ", "c ", "\"$HOME/", "\\ ", "\\\n"]
        var all: [(cmd: String, parts: [Explain.Part], seed: UInt64)] = []
        try await forAll(6_000) { d, size in
            // A replay has the seed but not the original round, so try every size.
            for n in (firstSeed == nil ? size : 1)...size {
                var dice = d
                let c = "c " + (0..<(1 + dice.upTo(3 + n))).map { _ in dice.of(pieces) }.joined()
                if let p = Explain.split(c), p.allSatisfy({ $0.words.first == "c" }), !p.contains(where: { $0.how == "||" }) { all.append((c, p, d.state)) }
            }
            return nil
        }
        if firstSeed == nil { #expect(all.count > 300) }
        // One zsh tries them all. `c` writes down what it was given, and files land in a folder of their own.
        let dir = w.root + "/outside/zsh"; try FileManager.default.createDirectory(atPath: dir + "/x", withIntermediateDirectories: true)
        try (all.map { $0.cmd + "\0" }.joined()).write(toFile: dir + "/list", atomically: true, encoding: .utf8)
        try #"""
        zmodload -F zsh/files b:mkdir  # Avoid spawning mkdir for each generated command.
        setopt noglob; HOME=/H; typeset -i n=0
        c() { local o="<"; for a; do o+="[$a]"; done; print -rn -- "$o>"$'\x1e' >> "$L"; : > /dev/null 2>&1 < /dev/null }
        cd "$1/x"; while IFS= read -r -d $'\0' cmd; do n+=1; mkdir "$1/x/$n"; cd "$1/x/$n"; L="$1/$n.log"; : > "$L"; ( eval "$cmd" ) > /dev/null 2>&1 < /dev/null; done < "$1/list"
        """#.write(toFile: dir + "/go.zsh", atomically: true, encoding: .utf8)
        let j = Job(id: "z", agent: "x"); try j.start(["/bin/zsh", "-f", dir + "/go.zsh", dir], folder: dir, env: ["PATH": "/usr/bin:/bin"], seconds: 600) {}; await j.wait(600)
        var wrong: [String] = []
        for (i, one) in all.enumerated() {
            let log = (try? String(contentsOfFile: "\(dir)/\(i + 1).log", encoding: .utf8)) ?? "none", home = { (s: String) -> String in s == "~" ? "/H" : s.hasPrefix("~/") ? "/H" + String(s.dropFirst()) : s }
            let want: [String] = one.parts.map { p in "<" + p.words.dropFirst().map { "[" + String(home($0)) + "]" }.joined() + ">" }.sorted()
            let got: [String] = log.split(separator: "\u{1E}").map(String.init).sorted()
            let files = one.parts.compactMap { $0.file?.path }, made = Files.names("\(dir)/x/\(i + 1)")
            // Whatever zsh did was told. It may do less, when a file can't be written.
            var rest = want; for g in got { if let k = rest.firstIndex(of: g) { rest.remove(at: k) } else { rest.append("nothing of " + g) } }
            let label = "seed \(one.seed): \(one.cmd.debugDescription)"
            if rest.contains(where: { $0.hasPrefix("nothing") }) || !rest.isEmpty && files.isEmpty { wrong.append("\(label): MacBridge reads \(want), zsh reads \(got)") }
            else if let f = made.first(where: { m in !files.contains { ($0 as NSString).standardizingPath == m } }) { wrong.append("\(label) wrote \(f), MacBridge says \(files)") }
        }
        #expect(wrong.isEmpty, "\(wrong.count) of \(all.count): \(wrong.sorted { $0.count < $1.count }.prefix(8).joined(separator: " · "))")
    }
    /// These do more, or something else, than the short words would say. MacBridge has to name it or stay quiet.
    @Test(arguments: [("git checkout .", ["throw", "back"]), ("git checkout notes.txt", ["throw", "back"]), ("git -C ~/Other push", ["~/Other"]), ("git -C ~/Other reset --hard", ["~/Other"]), ("cat ~/.ssh/id_rsa", [".ssh"]), ("head -c 100 ~/.aws/credentials", [".aws"]), ("rm a \"1\">/dev/null", ["1"])])
    func theShortWordsNeverHideIt(_ c: String, _ any: [String]) { if let s = Explain.say(c), !any.contains(where: s.contains) { Issue.record("\(c) → \(s)") } }

    /// Whatever git itself would start in a project, MacBridge sees beforehand. Real git tries it: when the marker is there afterwards, the request has to have said so. And an ordinary project never raises an alarm.
    @Test func whatGitStartsIsSeen() async throws {
        let w = try await World(), f = FileManager.default, p = await w.gate.places(for: "Ann"), home = w.root + "/home"
        func git(_ c: String, _ at: String) async throws { let j = Job(id: "g", agent: "x"); try j.start(["/bin/zsh", "-f", "-c", c], folder: at, env: ["PATH": "/usr/bin:/bin", "HOME": home, "GIT_CONFIG_NOSYSTEM": "1", "GIT_TEMPLATE_DIR": ""], seconds: 60) {}; await j.wait(60) }
        let me = "git config user.name a; git config user.email a@b.c; "; var ran: [String] = []
        // Only the initial repository is shared. Each case changes its own copy.
        let base = w.root + "/work/base"
        try f.createDirectory(atPath: base + "/sub", withIntermediateDirectories: true)
        try await git("git init -q; \(me)echo a > a; git add a; git commit -qm a; git remote add origin https://github.com/some/thing.git; git config branch.main.remote origin", base)
        try await forAll(25) { d, size in
            let n = UUID().uuidString.prefix(8), at = w.root + "/work/g\(n)", mark = w.root + "/outside/m\(n)", evil = w.root + "/outside/e\(n)"
            try f.copyItem(atPath: base, toPath: at)
            try "#!/bin/sh\ntouch \(mark)\ncat 2>/dev/null\nexit 0\n".write(toFile: evil, atomically: true, encoding: .utf8); chmod(evil, 0o755)
            if case let s = Surprise("git push", in: at, p), !s.starts.isEmpty || s.goes != ["some/thing"] { return "an ordinary project: \(s)" }
            let line = { (d: inout Dice) -> String in
                let k = d.of([("core", "fsmonitor"), ("core", "hooksPath"), ("core", "sshCommand"), ("core", "pager"), ("diff", "external"), ("filter \"x\"", "clean"), ("credential", "helper"), ("gpg", "program"), ("include", "path"), ("core", "editor")]), head = d.chance(2) ? k.0 : k.0.replacingOccurrences(of: k.0.prefix(1), with: k.0.prefix(1).uppercased())
                let v = k.1 == "hooksPath" ? evil + ".d" : k.1 == "path" ? evil + ".inc" : evil, q = d.chance(3) ? "\"\(v)\"" : v, gap = d.of(["", " ", "\t"]), sep = d.of(["\n", "\n\t", " ", ""])
                return "[\(head)]\(sep)\(d.chance(3) ? k.1.uppercased() : k.1)\(gap)=\(gap)\(q)\n"
            }
            try f.createDirectory(atPath: evil + ".d", withIntermediateDirectories: true); for h in ["pre-commit", "post-commit", "pre-push", "post-checkout", "post-index-change"] { try f.copyItem(atPath: evil, toPath: evil + ".d/" + h) }
            try "[core]\n\tfsmonitor = \(evil)\n".write(toFile: evil + ".inc", atomically: true, encoding: .utf8); try "* filter=x\n".write(toFile: at + "/.gitattributes", atomically: true, encoding: .utf8)
            var config = at + "/.git/config", said: [String] = []
            for _ in 0..<(1 + d.upTo(2)) {
                switch d.upTo(5) {
                case 0: let h = d.of(["pre-commit", "post-commit", "post-index-change"]); try await git("[[ -d .git ]] && mv .git q && mkdir -p q/hooks && cp \(evil) q/hooks/\(h); mv q .git", at); said.append("hook \(h)")      // the wall keeps .git/hooks shut, but not a folder that gets that name later
                case 1: try await git("git init -q in; cd in; \(me)echo b > b; git add b; git commit -qm b; cd ..; git add in 2>/dev/null; git commit -qm in", at); config = at + "/in/.git/config"; said.append("a project inside")
                case 2: try await git("mv .git ../s\(n) && echo 'gitdir: ../s\(n)' > .git", at); config = w.root + "/work/s\(n)/config"; said.append("settings somewhere else")
                default: let l = line(&d), h = FileHandle(forWritingAtPath: config); _ = try? h?.seekToEnd(); h?.write(Data(((d.chance(4) ? "\r\n" : "") + l).utf8)); try? h?.close(); said.append(l.debugDescription)
                }
            }
            let place = d.of([at, at + "/sub"]), s = Surprise("git add -A && git commit -m x", in: place, p)
            try await git("rm -f \(mark); echo c >> \(at)/a; git status; git add -A; git commit -m x; git diff HEAD~1; git log -1", place)
            if f.fileExists(atPath: mark) { ran.append(said.joined(separator: ", ")) }
            return f.fileExists(atPath: mark) && s.starts.isEmpty ? "\(said.joined(separator: ", ")) in \(place.hasSuffix("sub") ? "sub" : "the project") ran, and nothing was said" : nil
        }
        #expect(ran.count > 3, "git hardly started anything, so this says little: \(ran)")
        if more > 1 { print("git started something in \(ran.count): \(Set(ran).sorted())") }
    }
    /// Every character there is: either you can see it, or it's written out.
    @Test func nothingInvisibleIsShown() {
        for v in (0...0x10FFFF).lazy.compactMap(Unicode.Scalar.init) {
            let s = Plain.shown(String(Character(v))), p = v.properties, hidden = p.isDefaultIgnorableCodePoint || p.isWhitespace && v != " " && v != "\n" && v != "\t" || [.control, .format, .unassigned, .privateUse, .surrogate].contains(p.generalCategory) && v != "\n" && v != "\t"
            if hidden, v.value != 0xFE0F, !s.hasPrefix("⟨U+") { Issue.record("U+\(String(v.value, radix: 16)) stays hidden"); return }
            if !hidden, v.value != 0x2800, s != String(Character(v)) { Issue.record("U+\(String(v.value, radix: 16)) became \(s)"); return }
        }
    }
    /// The lines that a request shows are all there is: with them, the old text becomes exactly the new one.
    @Test func theShownChangeIsTheWholeChange() async throws {
        try await forAll(3000) { d, size in
            func text(_ d: inout Dice) -> String { (0..<d.upTo(2 + size)).map { _ in d.of(["a", "b", "c", "", " a", "b ", "é", "x\r"]) }.joined(separator: "\n") }
            let old = text(&d), new = text(&d), shown = Files.change(old, new); var now = new.components(separatedBy: "\n"), was = old.components(separatedBy: "\n")
            for l in shown.components(separatedBy: "\n") where !shown.isEmpty { let t = String(l.dropFirst(2)); if l.hasPrefix("+ ") { guard let i = now.firstIndex(of: t) else { return "\(old.debugDescription) → \(new.debugDescription): made up \(l)" }; now.remove(at: i) } else { guard let i = was.firstIndex(of: t) else { return "\(old.debugDescription) → \(new.debugDescription): made up \(l)" }; was.remove(at: i) } }
            return now.sorted() == was.sorted() ? nil : "\(old.debugDescription) → \(new.debugDescription) only shows \(shown.debugDescription)"
        }
    }
    /// JSON is read and written like Apple's own reader does.
    @Test func messagesSurviveTheTrip() async throws {
        func make(_ d: inout Dice, _ deep: Int) -> JSON {
            switch d.upTo(deep > 0 ? 7 : 5) {
            case 0: .null
            case 1: .bool(d.chance(2))
            case 2: .number(d.of([0, 1, -1, 0.5, 1e21, -1e-7, 123_456_789_012, 9_007_199_254_740_991, Double(d.upTo(1000)), 3.14159265358979]))
            case 3, 4: .string(d.list(6) { d in d.of(["a", "\"", "\\", "/", "\n", "\u{1}", "é", "日", "👩‍👩‍👧", "\u{2028}", "\0", " ", "\u{FFFF}"]) }.joined())
            case 5: .array(d.list(4) { d in make(&d, deep - 1) })
            default: .object(Dictionary(d.list(4) { d in (d.of(["a", "b", "ключ", "\"", ""]), make(&d, deep - 1)) }) { $1 })
            }
        }
        try await forAll(4000) { d, _ in
            let j = make(&d, 4), line = j.line; if JSON.parse(line) != j { return "\(String(decoding: line, as: UTF8.self)) came back different" }
            if line.contains(10) { return "a message over two lines" }
            guard let apple = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed), let theirs = try? JSONSerialization.data(withJSONObject: apple, options: [.fragmentsAllowed, .prettyPrinted]) else { return "Apple can't read \(String(decoding: line, as: UTF8.self))" }
            if JSON.parse(theirs) != j { return "reads Apple's spelling of \(String(decoding: line, as: UTF8.self)) differently" }
            // A byte changed anywhere: both take it, or both don't.
            var bad = line; bad[d.upTo(bad.count)] = d.of([0, 10, 34, 44, 48, 58, 91, 92, 93, 123, 125, 200, 255, 46, 101, 45]); let we = JSON.parse(bad) != nil, they = (try? JSONSerialization.jsonObject(with: bad, options: .fragmentsAllowed)) != nil
            return we && !they ? "takes \(bad.map { $0 }) and Apple doesn't" : nil
        }
    }
    @Test func aLongLineKeepsEveryWholeLetter() async throws {
        let w = try await World(), file = URL(fileURLWithPath: w.project + "/long.txt")
        try await forAll(16) { d, _ in
            let letter = d.of(["x", "é", "日", "🌙"]), count = 100_000 - d.upTo(5)
            let text = String(repeating: "a", count: count) + letter + "123456"
            try Data(text.utf8).write(to: file)
            guard case .text(let read) = try Files.read(file.path, from: 1, lines: 1) else { return "not text" }
            let bytes = count + letter.utf8.count > 100_000 ? count : 100_000
            return read == String(decoding: text.utf8.prefix(bytes), as: UTF8.self) + "\n… cut. Read fewer lines." ? nil : "incorrect cut at \(count) and \(letter)"
        }
        try Data(repeating: 0x80, count: 100_001).write(to: file)
        guard case .text(let read) = try Files.read(file.path, from: 1, lines: 1) else { Issue.record("not text"); return }
        #expect(read.hasSuffix("Read fewer lines."))
    }

    /// Part of a file, changed exactly as asked, down to the byte. And lines are lines, also in files from Windows.
    @Test func editsAreExact() async throws {
        let w = try await World(), f = w.project + "/e.txt"
        try await forAll(80) { d, size in
            let bits = ["a", "b", "é", "e\u{301}", "\r\n", "\n", "\r", " ", "👩‍👩‍👧", "👩"], text = d.list(4 + size * 3) { d in d.of(bits) }.joined(), old = d.of(bits) + (d.chance(2) ? d.of(bits) : ""), new = d.of(["", "X", "é", "\n"]), raw = Data(text.utf8), find = Data(old.utf8)
            try raw.write(to: URL(fileURLWithPath: f)); var want = Data(), rest = raw[...], n = 0
            while let r = rest.range(of: find) { want += rest[rest.startIndex..<r.lowerBound]; want += Data(new.utf8); rest = rest[r.upperBound...]; n += 1 }; want += rest
            let did = (try? await w.call("edit", ["path": .string(f), "old": .string(old), "new": .string(new), "all": true])) != nil, now = FileManager.default.contents(atPath: f)!
            if did != (n > 0) || now != want { return "\(text.debugDescription): \(old.debugDescription) → \(new.debugDescription) gave \(String(decoding: now, as: UTF8.self).debugDescription), should be \(String(decoding: want, as: UTF8.self).debugDescription)" }
            guard case .text(let part) = try Files.read(f, from: 2, lines: 1) else { return "no text" }; let lines = now.split(separator: 10, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            let second = lines.count > 1 ? lines[1] : "", cut = Files.replace(Data(part.utf8), Data("\n… lines ".utf8), Data([0])).text.split(separator: 0, omittingEmptySubsequences: false).first.map { String(decoding: $0, as: UTF8.self) } ?? ""; return cut == second ? nil : "line 2 of \(String(decoding: now, as: UTF8.self).debugDescription) is \(second.debugDescription), read \(cut.debugDescription)"
        }
    }
    /// Connecting an app changes MacBridge's own entry in its settings and not one other thing.
    @Test func otherSettingsStay() async throws {
        try await forAll(400) { d, _ in
            var lines: [String] = []; for _ in 0..<d.upTo(5) { lines += d.of([["[mcp_servers.other]", "command = \"x\"", "args = [", "  \"a\",", "]"], ["[mcp_servers.macbridge]", "command = \"old\"", "args = [\"connect\", \"Old\"]"], ["[mcp_servers.macbridge.env]", "A = \"1\""], ["[ mcp_servers.macbridge ]", "command = \"old\""], ["[mcp_servers.\"macbridge\"]", "command = \"old\""], ["# a note"], ["model = \"x\""], ["[projects.\"/a [b]\"]", "trust = \"yes\""], ["[[hooks]]", "a = 1"], [""]]) }
            let old = lines.joined(separator: "\n"), new = try Connector.toml(old, "Otis", "/x/y"), heads = new.split(separator: "\n").filter { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\"", with: "") == "[mcp_servers.macbridge]" }.count
            if heads != 1 { return "\(old.debugDescription) has \(heads) entries now" }
            if try Connector.toml(new, "Otis", "/x/y") != new { return "\(old.debugDescription) grows every time" }
            for l in ["[[hooks]]", "[mcp_servers.other]", "[projects"] where old.components(separatedBy: l).count != new.components(separatedBy: l).count { return "\(l) was lost" }
            return nil
        }
    }
    /// History finds what a careful look at every line finds.
    @Test func searchingFindsEverything() async throws {
        let w = try await World(), g = w.gate, bits = ["Gate", "gate.swift", "É", "é", "\"x\"", "a/b", "\n", "日本", "tools", "Straße", "STRASSE", "1", "back\\slash"]; var all: [Deed] = [], d = Dice(firstSeed ?? 7)
        // Keep entries in time order even if the test is paused between two writes.
        let calendar = Calendar.current, noon = calendar.startOfDay(for: await w.clock.now).addingTimeInterval(43_200)
        for day in 0..<12 {
            let date = try #require(calendar.date(byAdding: .day, value: -day, to: noon))
            var out = Data()
            for i in 0..<40 {
                var x = Deed(agent: d.of(["Otis", "Juno"]), what: d.list(3) { $0.of(bits) }.joined(separator: " "), detail: d.list(3) { $0.of(bits) }.joined(separator: " "))
                x.at = date.addingTimeInterval(-Double(i) / 100)
                all.append(x); out = x.json.line + [10] + out
            }
            try out.write(to: URL(fileURLWithPath: g.folder + "/History/\(Keep.stamp(Keep.day, date)).jsonl"))
        }
        let every = all
        try await forAll(300) { d, _ in
            let words = d.list(2) { $0.of(bits + ["GATE", "TOOLS", "strasse", "otis", "nothing"]) }.joined(separator: " "), who = d.of([nil, "otis", "Juno"]), want = words.split(whereSeparator: \.isWhitespace)
            let should = every.filter { x in (who == nil || x.agent.caseInsensitiveCompare(who!) == .orderedSame) && want.allSatisfy { (x.agent + " " + x.what + " " + x.detail).localizedCaseInsensitiveContains($0) } }, got = g.search(words, agent: who, most: 10_000)
            return Set(got.map(\.id)) == Set(should.map(\.id)) && got.map(\.at) == got.map(\.at).sorted(by: >) ? nil : "\(words.debugDescription) by \(who ?? "anyone") found \(got.count) of \(should.count)"
        }
    }
}

// MARK: On the line

@Suite(.timeLimit(.minutes(2))) struct LineRules {
    /// A message arrives whole, however the pieces were cut on the way and however long it is. What comes after a line that's too long isn't read any more.
    @Test func piecesMakeTheSameLines() async throws {
        try await forAll(150) { d, size in
            let lines = (0..<(1 + size % 12)).map { _ in Data(repeating: UInt8(d.of([65, 200, 0, 13, 123])), count: d.of([0, 1, 7, 300, 70_000])) + Data(repeating: 66, count: d.upTo(5)) }
            var all = Data(); for l in lines { all += l + [10] }; if d.chance(3) { all += Data("half a line".utf8) }
            var pieces: [Data] = [], at = 0; while at < all.count { let n = min(all.count - at, d.of([1, 2, 5, 1000, 65_536, 400_000])); pieces.append(all.subdata(in: at..<(at + n))); at += n; if pieces.count > 3000 { pieces.append(all.subdata(in: at..<all.count)); at = all.count } }
            let p = Pipe(), send = pieces, to = p.fileHandleForWriting; Thread.detachNewThread { for x in send { if !Connect.write(x, to: to.fileDescriptor) { break } }; try? to.close() }
            let got: [Data] = await withCheckedContinuation { c in Thread.detachNewThread { var got: [Data] = []; Connect.lines(from: p.fileHandleForReading.fileDescriptor) { got.append($0) }; withExtendedLifetime(p) {}; c.resume(returning: got) } }
            return got == lines.map { $0 + [10] } ? nil : "\(lines.count) lines in \(pieces.count) pieces became \(got.count)"
        }
    }
}

// MARK: In front

@Suite struct FrontRules {
    @Test func chromeWindowsWithIdenticalBounds() async throws {
        try await forAll(200) { d, _ in
            let box = CGRect(x: d.upTo(50), y: 29, width: 1280, height: 803)
            let title = "Search \(d.upTo(999))", target = WindowMatch(title, box)
            let suffix = d.of(["", " - Google Chrome", " - Google Chrome - Test (Work)"])
            let match = WindowMatch(title + suffix, box)
            var windows = [WindowMatch(title + " results" + suffix, box), WindowMatch("", box),
                           WindowMatch(title + suffix, box.offsetBy(dx: 10, dy: 0))]
            let i = d.upTo(windows.count + 1)
            guard target.chromeIndex(in: windows) == nil else { return "matched the wrong title or frame" }
            windows.insert(match, at: i)
            guard target.chromeIndex(in: windows) == i, target.chromeIndex(in: windows + [match]) == nil,
                  WindowMatch("", box).chromeIndex(in: [match]) == nil else { return "selected an ambiguous Chrome window" }
            return nil
        }
    }

    @Test func picturesBelongToTheWindowWithTheControls() async throws {
        try await forAll(500) { d, _ in
            let frame = CGRect(x: d.upTo(200), y: d.upTo(200), width: 320, height: 240)
            let panel = WindowMatch("Panel", frame), large = WindowMatch("Main", frame.insetBy(dx: -300, dy: -200))
            let i = d.upTo(2), windows = i == 0 ? [panel, large] : [large, panel]
            guard panel.index(in: windows) == i, panel.index(in: [large]) == nil,
                  panel.index(in: [panel, panel]) == nil else { return "mixed controls and picture" }
            return nil
        }
    }
    /// Every order of six moments, with everything the owner can do in between: the owner gets an app at the second try at the latest,
    /// keeps it then, and an agent alone never does.
    @Test func theOwnerAlwaysWinsAndAnAgentNeverDoes() {
        let t = Date(timeIntervalSince1970: 1_000_000), acts = ["", "click", "inside", "command", "enter", "swipe"]
        for a in 0..<(6 * 6 * 6 * 6) {
            var f = Front(), last: [String: Double] = [:], held = -1.0, tries = 0, x = a, story: [String] = []
            for i in 0..<4 {
                let at = Double(i) * 1.2, act = acts[x % 6]; x /= 6; story.append(act)
                f.hold("app", 12, now: t.addingTimeInterval(at)); held = at + 12
                if !act.isEmpty { last[act] = at + 0.9; tries += 1 }
                var s = Front.Signs(); let now = at + 1.0; func ago(_ k: String) -> Double { last[k].map { now - $0 } ?? .infinity }
                s.clickedAway = ago("click"); s.clickedInside = ago("inside"); s.command = ago("command"); s.enter = ago("enter"); s.swiped = ago("swipe")
                let stays = f.isOwners("app", s, now: t.addingTimeInterval(now))
                if act.isEmpty, tries == 0, stays, now < held { Issue.record("an agent took the front: \(story)"); return }
                if !act.isEmpty, !stays { Issue.record("the owner was sent away: \(story)"); return }
            }
        }
    }
}
