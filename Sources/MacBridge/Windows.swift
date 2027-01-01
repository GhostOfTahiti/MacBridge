import Bridge
@preconcurrency import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

enum Page { case gate, team, history, setup }

/// What the whole app shares: which page is open, Touch ID, and the scene.
@MainActor @Observable final class Desk {
    var page = Page.gate
    var picked: String?
    /// What History looks for.
    var words = ""
    /// The agent whose card is open on Your team.
    var card: Agent?
    /// The app in Setup whose own way round MacBridge is being explained.
    var aside: String?
    var touching: String?
    var note: String?
    /// Set while the sensor waits for a finger.
    private(set) var sensor: LAContext?
    private(set) var missed = false
    /// macOS only reads a finger for the active window, and only for one sensor view at a time.
    var popupOpen = false
    var active = true { didSet { if active, !oldValue { activeSince = .now } } }
    /// True while a finger is asked for something the owner does by hand. Requests don't listen meanwhile: macOS reads for one card at a time.
    @ObservationIgnored private(set) var asking = false
    @ObservationIgnored private var activeSince = Date.distantPast
    var ready: Bool { sensor != nil && active }
    @ObservationIgnored var listens = true
    @ObservationIgnored let stage = Stage(frame: .zero)
    @ObservationIgnored var touch: (String) async -> Bool = { _ in false }
    @ObservationIgnored let gate: Gate
    let isDemo: Bool
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    init(_ gate: Gate, demo: Bool = false) { self.gate = gate; isDemo = demo }

    /// A request on the screen listens for the finger by itself, so there's nothing to click first.
    func listen(_ a: Ask) async {
        try? await Task.sleep(for: .seconds(0.7))       // a finger that was already on the sensor doesn't count
        let c = LAContext()
        guard listens, !asking, sensor == nil, a.answer == nil, !Task.isCancelled else { return }
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { missed = true; return }
        c.localizedFallbackTitle = ""; sensor = c; missed = false
        try? await Task.sleep(for: .seconds(0.1))       // the view that shows the sensor has to be there first
        let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "let \(a.agent) \(a.title)")) ?? false
        guard sensor === c else { return }
        sensor = nil; missed = !ok
        guard ok, a.answer == nil else { return }
        touching = a.id; try? await Task.sleep(for: .seconds(0.7)); touching = nil      // the ridges fill in
        accept(a)
    }
    func stopListening() { let c = sensor; sensor = nil; missed = false; c?.invalidate() }
    private func accept(_ a: Ask) { guard a.answer == nil else { return }; stage.lastNo = false; gate.answer(a, .yes); say("\(a.agent) went through.") }

    // MARK: What the owner does by hand

    /// Opening the gate, giving an agent more, letting a phone in: the finger is read on a card of our own, like for a request.
    struct Own { let what: String; var sensor: LAContext?, missed = false, done = false }
    private(set) var own: Own?
    @ObservationIgnored private var ownDone: CheckedContinuation<Bool, Never>?
    @ObservationIgnored var ownActive = true { didSet { if ownActive, !oldValue { ownSince = .now; if own?.missed == true { read() } } else if !ownActive { own?.sensor?.invalidate() } } }
    @ObservationIgnored private var ownSince = Date.distantPast
    func finger(_ what: String) async -> Bool {
        stopListening(); asking = true; own = Own(what: what); defer { own?.sensor?.invalidate(); own = nil; asking = false }
        return await withCheckedContinuation { ownDone = $0; read() }
    }
    private func read() {
        guard let what = own?.what else { return }; let c = LAContext(); c.localizedFallbackTitle = ""; own?.sensor = c; own?.missed = false
        if isDemo { return }
        Task {
            try? await Task.sleep(for: .seconds(0.1))       // the view that shows the sensor has to be there first
            let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: what)) ?? false
            guard own?.sensor === c else { return }
            own?.sensor = nil; if ok { await done() } else { own?.missed = true }
        }
    }
    private func done() async { own?.done = true; try? await Task.sleep(for: .seconds(0.7)); ownDone?.resume(returning: true); ownDone = nil }      // the ridges fill in
    func cancelOwn() { guard own?.done == false else { return }; let c = own?.sensor; own?.sensor = nil; c?.invalidate(); ownDone?.resume(returning: false); ownDone = nil }
    /// If the card doesn't read the finger, pressing the moon asks through macOS's own window. After too many wrong fingers that one takes the Mac's password.
    func pressOwn() async {
        guard let o = own, !o.done, ownSince.timeIntervalSinceNow < -0.5 else { return }       // the press that brings the card back only wakes its sensor
        own?.sensor = nil; own?.missed = false; o.sensor?.invalidate(); let ok = await Desk.macOS(o.what); guard own != nil else { return }; if ok { await done() } else { own?.missed = true }
    }
    static func macOS(_ why: String) async -> Bool {
        let c = LAContext(); c.localizedFallbackTitle = ""; let finger = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return (try? await c.evaluatePolicy(finger ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication, localizedReason: why)) ?? false
    }

    /// The button asks once more, on a card of its own. No is one click.
    func allow(_ a: Ask) async {
        guard touching == nil else { return }
        // The press that brings the pop-up back to the front only wakes its sensor.
        if sensor != nil, activeSince.timeIntervalSinceNow > -0.5 { return }
        stopListening()
        touching = a.id
        asking = true; let ok = await touch("let \(a.agent) \(a.title)"); asking = false
        touching = nil
        if ok { accept(a) } else { missed = true }
    }
    func refuse(_ a: Ask) { stopListening(); stage.lastNo = true; gate.answer(a, .no); say("\(a.agent) was turned away. Nothing changed.") }
    /// Opening the gate wider needs a finger too. Making it tighter doesn't.
    func loosen(_ what: String, _ then: () -> Void) async { if await touch(what) { then() } }
    func setShut(_ on: Bool) async { if on { gate.setShut(true) } else { await loosen("open the gate") { gate.setShut(false) } } }
    func say(_ s: String) { note = s; Task { try? await Task.sleep(for: .seconds(7)); if note == s { note = nil } } }
}

/// The main window: one header, four pages.
struct Window: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    var body: some View {
        ZStack(alignment: .topLeading) {
            Look.night
            switch desk.page {
            case .gate: GatePage()
            case .team: TeamPage()
            case .history: HistoryPage()
            case .setup: SetupPage()
            }
            HStack(spacing: 8) {
                Spacer()
                if desk.page != .gate { item("Back to the gate", .gate) }
                ForEach([("Team", Page.team), ("History", .history), ("Setup", .setup)], id: \.0) { n, p in if desk.page != p { item(n, p) } }
                Button(gate.shut ? "Open the gate" : "Shut the gate") { Task { await desk.setShut(!gate.shut) } }.buttonStyle(Quiet(height: 36, wide: false))
            }.padding(.horizontal, 20).frame(height: 56)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).preferredColorScheme(.dark).tint(Look.lilac)
    }
    private func item(_ name: String, _ p: Page) -> some View {
        Button(name) { desk.page = p }.buttonStyle(Quiet(height: 36, wide: false, fill: .clear, color: Color(hex: "#D8D0EA")))
    }
}

/// The gate itself: who's here on the left, the scene on the right.
struct GatePage: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    @State private var hover: Int?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in
            let lines = gate.lastHour(), ask = gate.asks.first
            ZStack(alignment: .topLeading) {
                SceneView(shown: Shown(shut: gate.shut, asking: ask?.agent, picked: ask == nil ? desk.picked : nil, lines: lines), stage: desk.stage) { hover = $0 }
                    .offset(x: 460).accessibilityElement().accessibilityLabel(words(lines))
                Group { if let ask, !gate.shut { Asking(ask: ask) } else { here } }
                    .frame(width: 408, alignment: .topLeading).padding(.leading, 40).padding(.top, 96)
                Text(ask?.plain.isEmpty == false && !gate.shut ? "" : caption(lines)).small(Look.quiet).padding(.leading, 40).frame(width: 460, height: 760 - 28, alignment: .bottomLeading)
            }
        }
    }

    private var people: [(Agent, Gate.Working?)] {
        let on = gate.team.filter { !$0.makers.isEmpty }.map { ($0, gate.working[$0.name].flatMap { $0.last > .now.addingTimeInterval(-900) ? $0 : nil }) }
        return Array(on.sorted { ($0.1?.last ?? .distantPast) > ($1.1?.last ?? .distantPast) }.prefix(4))
    }
    private var here: some View {
        let list = people, busy = list.filter { $0.1 != nil && !$0.0.resting }.map(\.0.name)
        return VStack(alignment: .leading, spacing: 0) {
            Text(gate.shut ? "The gate is shut" : "The gate is open").type(40, .medium).kerning(-0.4)
            Text(gate.trouble ?? (gate.shut ? "Nothing gets in until you open it again." : desk.note ?? sentence(busy))).type(16, .regular, Look.soft).padding(.top, 6)
            VStack(spacing: 4) { ForEach(list, id: \.0.id) { AgentRow(agent: $0.0, now: $0.1) } }.padding(.top, 26).padding(.horizontal, -14)
            if list.isEmpty { Button("Let your first agent in") { desk.page = .team }.buttonStyle(Main(height: 52)).frame(width: 260) }
        }
    }
    private func caption(_ l: [String: [Int]]) -> String {
        let all = (0..<12).map { i in l.values.reduce(0) { $0 + $1[i] } }, total = all.reduce(0, +)
        if let h = hover { return "\(h == 0 ? "Right now" : "\(h * 5) minutes ago"): \(all[h]) \(all[h] == 1 ? "thing" : "things") done." }
        if let p = desk.picked, gate.asks.isEmpty { return "\(p) did \(l[p]?.reduce(0, +) ?? 0) of the \(total) things done this hour." }
        return total == 0 ? "The water fills with lines as your agents work." : "Each line is five minutes of work, newest on top."
    }
    private func words(_ l: [String: [Int]]) -> String { "The last hour: " + l.map { "\($0.key) did \($0.value.reduce(0, +)) things" }.sorted().joined(separator: ", ") }
}

/// "Ada, Kepler and Juno are working."
func sentence(_ n: [String]) -> String {
    switch n.count { case 0: "Nobody is working."; case 1: "\(n[0]) is working."; default: "\(n.dropLast().joined(separator: ", ")) and \(n.last!) are working." }
}

struct AgentRow: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let agent: Agent, now: Gate.Working?
    var body: some View {
        let open = desk.picked == agent.name, dim = agent.resting || gate.shut || now == nil
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Look.settle) { desk.picked = open ? nil : agent.name } } label: {
                HStack(spacing: 20) {
                    Coin(agent: agent, size: 62).opacity(dim ? 0.45 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.name).type(17, .medium)
                        Text(agent.resting ? "Paused by you" : gate.shut ? "Waiting for the gate" : now?.doing ?? "Not here right now").aside().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let now, !dim, ago(now.since) != "now" { Text(ago(now.since)).small(Look.quiet).monospacedDigit() }
                }.padding(.vertical, 10).padding(.leading, 20).padding(.trailing, 14)
            }.buttonStyle(Row(on: open, corner: 18)).accessibilityHint(open ? "Hides its controls" : "Shows its controls")
            if open { Sand(agent: agent).frame(height: 50).padding(.top, -6); Controls(agent: agent).padding(.leading, 20).padding(.bottom, 14).padding(.top, 4) }
        }
        .background(open ? Look.panel : .clear, in: .rect(cornerRadius: 18))
    }
}

/// What an agent may use, and the ways to stop it.
struct Controls: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let agent: Agent
    @State private var sure = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Power.allCases, id: \.self) { p in
                    let on = agent.powers.contains(p)
                    Button(p.rawValue) {
                        if on { gate.change(agent.id) { $0.powers.remove(p) } } else { Task { await desk.loosen("give \(agent.name) \(p.rawValue)") { gate.change(agent.id) { $0.powers.insert(p) } } } }
                    }
                    .type(14, .medium, on ? Look.ink : Look.quiet).padding(.horizontal, 12).frame(height: 36)
                    .background(on ? Look.lilac.opacity(0.16) : .clear, in: .rect(cornerRadius: 10)).overlay { if !on { RoundedRectangle(cornerRadius: 10).strokeBorder(Look.lilac.opacity(0.22)) } }
                    .buttonStyle(.plain).pressable().accessibilityValue(on ? "On" : "Off")
                }
            }
            HStack(spacing: 20) {
                Button(agent.resting ? "Let \(agent.name) work" : "Pause \(agent.name)") {
                    if agent.resting { Task { await desk.loosen("let \(agent.name) work again") { gate.setResting(agent, false) } } } else { gate.setResting(agent, true) }
                }.buttonStyle(Link())
                Button(sure ? "Yes, remove \(agent.name)" : "Remove from this Mac") { if sure { gate.remove(agent); desk.picked = nil } else { sure = true } }.buttonStyle(Link(color: sure ? Look.amber : Look.soft))
            }
        }.onChange(of: agent.id) { _, _ in sure = false }
    }
}

/// A request inside the main window.
struct Asking: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let ask: Ask
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Coin(agent: gate.face(ask.agent), size: ask.plain.isEmpty ? 112 : 92, gap: 4, ring: 3).padding(.leading, 7)
            Text("\(ask.agent) wants to \(ask.title)").type(34, .medium).kerning(-0.3).lineLimit(3).minimumScaleFactor(0.7).padding(.top, 24)
            Facts(ask: ask, fill: Look.panel).padding(.top, 18)
            VStack(spacing: 10) {
                Button(desk.ready ? "Touch the sensor to allow" : "Allow with Touch ID") { Task { await desk.allow(ask) } }.buttonStyle(Main(height: 52)).background { Sensor(popup: false) }
                Button("Don't allow") { desk.refuse(ask) }.buttonStyle(Quiet(height: 48))
            }.padding(.top, 20)
            Left(ask: ask, tail: " left. No answer counts as a no.").padding(.top, 12)
        }.id(ask.id).transition(.opacity).task(id: ask.id) { if !desk.popupOpen { await desk.listen(ask) } }.onDisappear { if !desk.popupOpen { desk.stopListening() } }
    }
}
/// The facts come from MacBridge. The agent's own words are always marked as its own.
struct Facts: View {
    let ask: Ask, fill: Color
    @State private var raw = false          // the command itself, in place of what it does
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if !ask.quote.isEmpty { if ask.plain.isEmpty || raw { Text(ask.quote).type(16, .medium).lineLimit(3) } else { Text(ask.plain).type(15, .medium).fixedSize(horizontal: false, vertical: true) } }
                Text(ask.note).small().fixedSize(horizontal: false, vertical: true)
                if !ask.plain.isEmpty { Button(raw ? "Show it in plain words" : "Show the command") { raw.toggle() }.buttonStyle(Link()) }
            }.padding(.horizontal, 17).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).background(fill, in: .rect(cornerRadius: 14)).help(ask.whole)
            if !ask.why.isEmpty { Text("\(ask.agent) says: \(ask.why)").aside().lineLimit(3) }
        }
    }
}
struct Left: View {
    let ask: Ask; var tail = " left"
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let s = max(0, Int(ask.until?.timeIntervalSinceNow ?? 0))
            Text(ask.until == nil ? "Waits until you answer." : "\(s / 60):\(String(format: "%02d", s % 60))\(tail)").small(Look.amber).monospacedDigit()
        }
    }
}

// MARK: Touch ID pop-up

struct AskPanel: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let ask: Ask
    /// Plain words need a little more room than the start of a command, because all of them have to be there.
    static func size(_ a: Ask) -> CGSize { a.plain.isEmpty ? CGSize(width: 668, height: 388) : CGSize(width: 722, height: 424) }
    var body: some View {
        let a = gate.face(ask.agent)
        HStack(alignment: ask.plain.isEmpty ? .top : .center, spacing: 46) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        ZStack {
                            Circle().stroke(Color(hex: "#2A2140"), lineWidth: 4)
                            Circle().trim(from: 0, to: ask.until.map { max(0, $0.timeIntervalSinceNow / ask.lasts) } ?? 1).stroke(Color(hex: a.color), style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: ask.until?.timeIntervalSinceNow)
                        }
                    }.geometryGroup().padding(2).frame(width: 226, height: 226)
                    Coin(agent: a, size: 205, gap: 0, ring: 0).frame(width: 226, height: 226)
                    Sensor(popup: true).frame(width: 40, height: 40).offset(x: -14, y: -14)
                    Button { Task { await desk.allow(ask) } } label: { Finger(on: desk.touching == ask.id || ask.answer == .yes) }
                        .buttonStyle(.plain).pressable().offset(x: 12, y: 12).accessibilityLabel("Allow with Touch ID")
                }
                Text(ask.answer != nil ? " " : desk.missed || !desk.active ? "Press the moon" : "Touch to allow").type(16, .medium).padding(.top, 22)
                if ask.answer == nil { Left(ask: ask) } else { Text(" ").type(14) }
            }.frame(width: 226)
            // The question keeps its place after the answer, so the photo and its ring don't move.
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(ask.agent) wants to \(ask.title)").type(25, .medium).lineLimit(3).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
                    Facts(ask: ask, fill: Look.raised).padding(.top, 14)
                    Spacer(minLength: 12)
                    Button("Don't allow") { desk.refuse(ask) }.buttonStyle(Quiet())
                }.opacity(ask.answer == nil ? 1 : 0).allowsHitTesting(ask.answer == nil).accessibilityHidden(ask.answer != nil)
                if let r = ask.answer {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(r == .yes ? "Allowed this once" : r == .no ? "Not allowed" : r == .stopped ? "Cancelled" : "Time ran out").type(25, .medium)
                        Text(r == .yes ? "\(ask.agent) has been told." : "\(ask.agent) has been told. Nothing changed.").type(16, .regular, Look.soft)
                    }
                }
            }.frame(width: AskPanel.size(ask).width - 338)
        }
        .padding(.init(top: 34, leading: 32, bottom: 32, trailing: 34)).frame(width: AskPanel.size(ask).width, height: AskPanel.size(ask).height).background(Look.night).preferredColorScheme(.dark)
        .task(id: ask.id) { await desk.listen(ask) }.onDisappear { desk.stopListening() }
    }
}

/// Apple's own sensor view. While it's in the window, macOS reads the finger here and doesn't open a window of its own.
struct Sensor: View {
    @Environment(Desk.self) private var desk
    let popup: Bool
    var body: some View { if popup == desk.popupOpen, let c = desk.sensor { Reader(context: c).id(ObjectIdentifier(c)).accessibilityHidden(true) } }
}
private struct Reader: NSViewRepresentable {
    let context: LAContext
    func makeNSView(context c: Context) -> LAAuthenticationView { LAAuthenticationView(context: context, controlSize: .small) }
    func updateNSView(_ v: LAAuthenticationView, context c: Context) {}
}
/// The same card for what the owner does by hand, such as opening the gate.
struct TouchPanel: View {
    @Environment(Desk.self) private var desk
    static let size = CGSize(width: 580, height: 268)
    var body: some View {
        HStack(spacing: 40) {
            VStack(spacing: 16) {
                ZStack {
                    if let c = desk.own?.sensor, !desk.isDemo { Reader(context: c).id(ObjectIdentifier(c)).frame(width: 40, height: 40).accessibilityHidden(true) }
                    Button { Task { await desk.pressOwn() } } label: { Finger(on: desk.own?.done == true).scaleEffect(1.55).frame(width: 143, height: 143) }.buttonStyle(.plain).pressable().accessibilityLabel("Use Touch ID")
                }
                Text(desk.own?.done == true ? " " : desk.own?.missed == true ? "Press the moon" : "Touch to allow").type(16, .medium)
            }.frame(width: 150)
            VStack(alignment: .leading, spacing: 0) {
                Text((desk.own?.what.prefix(1).uppercased() ?? "") + (desk.own?.what.dropFirst() ?? "")).type(25, .medium).lineLimit(3).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
                Text("Only your finger can do this.").aside().padding(.top, 8)
                Spacer(minLength: 12)
                Button("Cancel") { desk.cancelOwn() }.buttonStyle(Quiet()).keyboardShortcut(.cancelAction)
            }.padding(.vertical, 6)
        }.padding(.init(top: 32, leading: 38, bottom: 32, trailing: 34)).frame(width: Self.size.width, height: Self.size.height).background(Look.night).preferredColorScheme(.dark)
    }
}
/// The moon with a fingerprint in it. The ridges fill in while macOS reads the finger.
struct Finger: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(Look.night)
            Circle().fill(Look.moonlight).padding(5.5)
            ZStack {
                Ridges().stroke(Color(hex: "#A98BEA"), style: .init(lineWidth: 2.3, lineCap: .round))
                Ridges().trim(from: 0, to: on ? 1 : 0).stroke(Color(hex: "#5A1DB8"), style: .init(lineWidth: 2.6, lineCap: .round)).animation(.timingCurve(0.4, 0, 0.3, 1, duration: 1), value: on)
            }.clipShape(Circle().inset(by: 7.5))
        }.frame(width: 92, height: 92).contentShape(Circle())
    }
}
struct Ridges: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let c = CGPoint(x: r.midX, y: r.midY + 2)
        // Rings that never quite close, each opening somewhere else, like the whorl of a thumb.
        for (i, gap) in [200.0, 35, 300, 120, 245, 60, 180, 330].enumerated() {
            let radius = 3.2 + Double(i) * 5, wide = i == 0 ? 90.0 : 200 / radius + 12
            var first = true
            for s in stride(from: gap + wide / 2, through: gap + 360 - wide / 2, by: 4) {
                let a = s * .pi / 180, wobble = radius + sin(a * 2 + Double(i)) * 0.7
                let q = CGPoint(x: c.x + cos(a) * wobble * 0.94, y: c.y + sin(a) * wobble * 1.08)
                if first { p.move(to: q); first = false } else { p.addLine(to: q) }
            }
        }
        return p
    }
}

// MARK: Menu bar panel

struct MenuPanel: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let open: () -> Void
    var body: some View {
        let ask = gate.asks.first
        let asking = gate.asks.compactMap { a in gate.agent(a.agent) }
        let busy = gate.working.filter { $0.value.last > .now.addingTimeInterval(-900) }.compactMap { n, w in gate.agent(n).map { ($0, w) } }.filter { b in !b.0.resting && !asking.contains { $0.id == b.0.id } }.sorted { $0.1.last > $1.1.last }
        let rows = asking.map { ($0, "Needs your OK", true) } + busy.map { ($0.0, gate.shut ? "Waiting for the gate" : $0.1.doing, false) }
        VStack(alignment: .leading, spacing: 0) {
            Moonrise(shut: gate.shut, bar: gate.shut || ask != nil).frame(width: 360, height: 232)
            VStack(alignment: .leading, spacing: 2) {
                Text(gate.shut ? "The gate is shut" : ask.map { "\($0.agent) needs you" } ?? "The gate is open").type(22, .medium)
                Text(gate.shut ? "Nothing gets in until you open it again." : busy.isEmpty ? (ask == nil ? "Nobody is working." : "Nobody else is working.") : busy.count > 3 ? "\(busy.count) agents are working." : sentence(busy.map(\.0.name))).aside()
                if let p = gate.phones.first { Text(gate.reached ? "\(p.name) connected" : "\(p.name) can't reach this Mac right now").small(gate.reached ? Look.lilac : Look.amber) }
            }.padding(.horizontal, 20)
            VStack(spacing: 2) {
                ForEach(rows.prefix(3), id: \.0.id) { a, doing, needs in
                    Button { desk.page = .gate; desk.picked = needs ? nil : a.name; open() } label: {
                        HStack(spacing: 18) {
                            Coin(agent: a, size: 50, gap: 2.5, ring: 2)
                            VStack(alignment: .leading, spacing: 0) { Text(a.name).type(16, .medium); Text(doing).small(needs ? Look.amber : Look.soft).lineLimit(1) }
                            Spacer(minLength: 0)
                        }.padding(.leading, 18).padding(.trailing, 12).frame(height: 76)
                    }.buttonStyle(Row())
                }
            }.padding(.horizontal, 8).padding(.top, 14)
            HStack(spacing: 10) {
                Button(gate.shut ? "Open the gate" : "Shut the gate") { Task { await desk.setShut(!gate.shut) } }.buttonStyle(Quiet()).frame(width: 142)
                Button("Open MacBridge", action: open).buttonStyle(Main())
            }.lineLimit(1).padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 18)
        }.frame(width: 360).background(Look.night).preferredColorScheme(.dark)
    }
}
/// The small scene on top of the menu bar panel.
struct Moonrise: View {
    let shut: Bool, bar: Bool
    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                Circle().fill(Look.moonlight)
                Circle().fill(Color(hex: "#0B0912")).padding(-1).offset(x: shut ? -14 : -168)
            }.frame(width: 160, height: 160).clipShape(Circle()).offset(y: 24).frame(height: 164, alignment: .top).clipped()
            Image(nsImage: Look.torii).resizable().interpolation(.high).frame(width: 166, height: 140).offset(y: 28)
            if bar { Image(nsImage: Look.bar).resizable().interpolation(.high).frame(width: 164, height: 15).offset(y: 122).transition(.opacity) }
            VStack(spacing: 7) {
                ForEach(0..<5) { i in Capsule().fill(Color(hex: ["#D9CBFF", "#C2ACFD", "#A588F0", "#8766DA", "#6B4ABF"][i])).frame(width: [92, 150, 118, 168, 104][i], height: 3 + CGFloat(i) * 0.6) }
            }.opacity(shut ? 0.35 : 1).offset(y: 174)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).animation(Look.settle, value: shut).animation(Look.settle, value: bar).accessibilityHidden(true)
    }
}
