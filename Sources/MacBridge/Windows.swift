import Bridge
@preconcurrency import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

enum Page { case gate, team, history, setup }

/// What the whole app shares: which page is open, Touch ID, and the scene.
@MainActor @Observable final class Desk {
    var page = Page.gate
    var picked: String?
    var touching: String?
    var note: String?
    /// Set while the sensor waits for a finger.
    private(set) var sensor: LAContext?
    private(set) var missed = false
    /// macOS only reads a finger for the active window, and only for one sensor view at a time.
    var popupOpen = false
    var active = true { didSet { if active, !oldValue { activeSince = .now } } }
    /// True while macOS shows its own Touch ID window.
    @ObservationIgnored private(set) var asking = false
    @ObservationIgnored private var activeSince = Date.distantPast
    var ready: Bool { sensor != nil && active }
    @ObservationIgnored var listens = true
    @ObservationIgnored let stage = Stage(frame: .zero)
    @ObservationIgnored var touch: (String) async -> Bool = { _ in false }
    @ObservationIgnored let gate: Gate
    init(_ gate: Gate) { self.gate = gate }

    /// Requests that are longer than their box, and the ones that were read to the end. Nobody can allow what they couldn't see.
    var long: Set<Ask.ID> = []
    var read: Set<Ask.ID> = []
    func unread(_ a: Ask) -> Bool { long.contains(a.id) && !read.contains(a.id) }

    /// A request on the screen listens for the finger by itself, so there's nothing to click first.
    func listen(_ a: Ask) async {
        try? await Task.sleep(for: .seconds(0.7))       // a finger that was already on the sensor doesn't count
        while unread(a), a.answer == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        let c = LAContext()
        guard listens, sensor == nil, a.answer == nil, !Task.isCancelled else { return }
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

    /// The button asks through macOS's own window, which also takes the Mac's password. No is one click.
    func allow(_ a: Ask) async {
        guard touching == nil, !unread(a) else { return }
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
        .frame(width: 1180, height: 760).preferredColorScheme(.dark).tint(Look.lilac)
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
                    .frame(width: 400, alignment: .topLeading).padding(.leading, 40).padding(.top, 104)
                Text(ask.map { $0.warning != nil || desk.long.contains($0.id) } == true && !gate.shut ? "" : caption(lines)).type(14, .regular, Look.quiet).padding(.leading, 40).frame(width: 460, height: 760 - 28, alignment: .bottomLeading)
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
                    Coin(agent: agent, size: 48).opacity(dim ? 0.45 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.name).type(17, .medium)
                        Text(agent.resting ? "Paused by you" : gate.shut ? "Waiting for the gate" : now?.doing ?? "Not here right now").type(15, .regular, Look.soft).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let now, !dim, ago(now.since) != "now" { Text(ago(now.since)).type(14, .regular, Look.quiet).monospacedDigit() }
                }.padding(.vertical, 12).padding(.leading, 20).padding(.trailing, 14)
            }.buttonStyle(Row(on: open, corner: 18)).accessibilityHint(open ? "Hides its controls" : "Shows its controls")
            if open { Controls(agent: agent).padding(.leading, 88).padding(.bottom, 14).padding(.top, 2) }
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
                    .font(.custom("ZenKakuGothicNew-Medium", fixedSize: 14)).foregroundStyle(on ? Look.ink : Look.quiet).padding(.horizontal, 12).frame(height: 36)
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
        }
    }
}

/// A request inside the main window.
struct Asking: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let ask: Ask
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Coin(agent: gate.agent(ask.agent) ?? .init(name: ask.agent, role: "", group: "", color: "#F0AE55"), size: 92, gap: 4, ring: 3).padding(.leading, 7)
            Text("\(ask.agent) wants to \(ask.title)").type(34, .medium).kerning(-0.3).lineLimit(3).minimumScaleFactor(0.7).padding(.top, 24)
            Facts(ask: ask, fill: Look.panel, room: ask.warning == nil ? 130 : 96).padding(.top, 18)
            VStack(spacing: 10) {
                Button(desk.unread(ask) ? "Scroll down to read it all" : desk.ready ? "Touch the sensor to allow" : "Allow with Touch ID") { Task { await desk.allow(ask) } }.buttonStyle(Main(height: 52)).disabled(desk.unread(ask)).opacity(desk.unread(ask) ? 0.55 : 1).background { Sensor(popup: false) }
                Button("Don't allow") { desk.refuse(ask) }.buttonStyle(Quiet(height: 48))
            }.padding(.top, 20)
            Left(ask: ask, tail: " left. No answer counts as a no.").padding(.top, 12)
        }.id(ask.id).transition(.opacity).task(id: ask.id) { if !desk.popupOpen { await desk.listen(ask) } }.onDisappear { if !desk.popupOpen { desk.stopListening() } }
    }
}
/// The facts come from MacBridge. The agent's own words are always marked as its own.
struct Facts: View {
    let ask: Ask, fill: Color
    var room: CGFloat = 66
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Whole(ask: ask, room: room)
                Text(ask.note).type(14, .regular, Look.soft).fixedSize(horizontal: false, vertical: true)
                if let w = ask.warning { Text(w).type(14, .medium, Look.amber).fixedSize(horizontal: false, vertical: true) }
            }.padding(.horizontal, 17).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).background(fill, in: .rect(cornerRadius: 14))
            if !ask.why.isEmpty { Text("\(ask.agent) says: \(ask.why)").type(15, .regular, Look.soft).lineLimit(3) }
        }
    }
}
/// All of what a yes allows. When it doesn't fit it scrolls, and only its end makes a yes possible.
struct Whole: View {
    @Environment(Desk.self) private var desk
    let ask: Ask, room: CGFloat
    @State private var tall: CGFloat?
    var body: some View {
        if !ask.full.isEmpty {
            ScrollView {
                Text(ask.full).font(ask.code ? .system(size: 13, weight: .medium, design: .monospaced) : .custom("ZenKakuGothicNew-Medium", fixedSize: 16)).foregroundStyle(Look.ink)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in tall = h; if h > room + 1 { desk.long.insert(ask.id) } else { desk.long.remove(ask.id) } }
            }
            .scrollDisabled((tall ?? 0) <= room + 1).scrollIndicators(desk.unread(ask) ? .visible : .automatic).frame(height: min(tall ?? room, room))
            .onScrollGeometryChange(for: Bool.self) { g in g.contentSize.height > 0 && g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 6 } action: { _, end in if end, (tall ?? 0) > room { desk.read.insert(ask.id) } }
            .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(desk.unread(ask) ? 0.15 : 1)], startPoint: .top, endPoint: .bottom).frame(height: min(22, (tall ?? 0) / 3)) } }
        }
    }
    /// How tall a pop-up has to be for this request, within reason.
    static func extra(_ ask: Ask) -> CGFloat {
        let wide = ask.code ? 33 : 30, lines = ask.full.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + max(1, ($1.count + wide - 1) / wide) }
        return min(190, CGFloat(max(0, lines - 3)) * 17) + (ask.warning == nil ? 0 : 84)
    }
}
struct Left: View {
    let ask: Ask; var tail = " left"
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let s = max(0, Int(ask.until?.timeIntervalSinceNow ?? 0))
            Text(ask.until == nil ? "Waits until you answer." : "\(s / 60):\(String(format: "%02d", s % 60))\(tail)").type(14, .regular, Look.amber).monospacedDigit()
        }
    }
}

// MARK: Touch ID pop-up

struct AskPanel: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    let ask: Ask
    @State private var over: Ask.Answer?
    var body: some View {
        let a = gate.agent(ask.agent) ?? Agent(name: ask.agent, role: "", group: "", color: "#F0AE55")
        HStack(alignment: .top, spacing: 46) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        ZStack {
                            Circle().stroke(Color(hex: "#2A2140"), lineWidth: 4)
                            Circle().trim(from: 0, to: ask.until.map { max(0, $0.timeIntervalSinceNow / 120) } ?? 1).stroke(Color(hex: a.color), style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: ask.until?.timeIntervalSinceNow)
                        }
                    }.padding(2).frame(width: 208, height: 208)
                    Coin(agent: a, size: 188, gap: 0, ring: 0).frame(width: 208, height: 208)
                    Sensor(popup: true).frame(width: 40, height: 40).offset(x: -14, y: -14)
                    Button { Task { await desk.allow(ask) } } label: { Finger(on: desk.touching == ask.id || ask.answer == .yes) }
                        .buttonStyle(.plain).pressable().offset(x: 12, y: 12).accessibilityLabel("Allow with Touch ID")
                }
                Text(ask.answer != nil ? " " : desk.unread(ask) ? "Scroll to the end first" : desk.missed || !desk.active ? "Press the moon" : "Touch to allow").type(16, .medium).padding(.top, 22)
                if ask.answer == nil { Left(ask: ask) } else { Text(" ").type(14) }
            }.frame(width: 208)
            VStack(alignment: .leading, spacing: 0) {
                if let r = ask.answer {
                    Spacer()
                    Text(r == .yes ? "Allowed this once" : r == .no ? "Not allowed" : r == .stopped ? "Cancelled" : "Time ran out").type(25, .medium)
                    Text(r == .yes ? "\(ask.agent) has been told." : "\(ask.agent) has been told. Nothing changed.").type(16, .regular, Look.soft).padding(.top, 8)
                    Spacer()
                } else {
                    Text("\(ask.agent) wants to \(ask.title)").type(25, .medium).lineLimit(3).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
                    Facts(ask: ask, fill: Look.raised, room: 66 + Whole.extra(ask) - (ask.warning == nil ? 0 : 84)).padding(.top, 14)
                    Spacer(minLength: 12)
                    Button("Don't allow") { desk.refuse(ask) }.buttonStyle(Quiet())
                }
            }.frame(width: 300)
        }
        .padding(.init(top: 34, leading: 32, bottom: 32, trailing: 34)).frame(width: 620, height: 350 + Whole.extra(ask)).background(Look.night).preferredColorScheme(.dark)
        .task(id: ask.id) { await desk.listen(ask) }.onDisappear { desk.stopListening() }
    }
}

/// Apple's own sensor view. While it's in the window, macOS reads the finger here and doesn't open a window of its own.
struct Sensor: View {
    @Environment(Desk.self) private var desk
    let popup: Bool
    var body: some View { if popup == desk.popupOpen, let c = desk.sensor { Reader(context: c).id(ObjectIdentifier(c)).accessibilityHidden(true) } }
    private struct Reader: NSViewRepresentable {
        let context: LAContext
        func makeNSView(context c: Context) -> LAAuthenticationView { LAAuthenticationView(context: context, controlSize: .small) }
        func updateNSView(_ v: LAAuthenticationView, context c: Context) {}
    }
}
/// The moon with a fingerprint in it. The ridges fill in while macOS reads the finger.
struct Finger: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(Look.night)
            Circle().fill(LinearGradient(colors: [Color(hex: "#F0E9FF"), Color(hex: "#C6AFFB")], startPoint: .top, endPoint: .bottom)).padding(5.5)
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
        let busy = gate.working.filter { $0.value.last > .now.addingTimeInterval(-900) }.compactMap { n, w in gate.agent(n).map { ($0, w) } }.filter { b in !asking.contains { $0.id == b.0.id } }.sorted { $0.1.last > $1.1.last }
        let rows = asking.map { ($0, "Needs your OK", true) } + busy.map { ($0.0, gate.shut ? "Waiting for the gate" : $0.1.doing, false) }
        VStack(alignment: .leading, spacing: 0) {
            Moonrise(shut: gate.shut, bar: gate.shut || ask != nil).frame(width: 360, height: 232)
            VStack(alignment: .leading, spacing: 2) {
                Text(gate.shut ? "The gate is shut" : ask.map { "\($0.agent) needs you" } ?? "The gate is open").type(22, .medium)
                Text(gate.shut ? "Nothing gets in until you open it again." : busy.isEmpty ? (ask == nil ? "Nobody is working." : "Nobody else is working.") : busy.count > 3 ? "\(busy.count) agents are working." : sentence(busy.map(\.0.name))).type(15, .regular, Look.soft)
            }.padding(.horizontal, 20)
            VStack(spacing: 2) {
                ForEach(rows.prefix(3), id: \.0.id) { a, doing, needs in
                    Button { desk.page = .gate; desk.picked = needs ? nil : a.name; open() } label: {
                        HStack(spacing: 18) {
                            Coin(agent: a, size: 40, gap: 2.5, ring: 2)
                            VStack(alignment: .leading, spacing: 0) { Text(a.name).type(16, .medium); Text(doing).type(14, .regular, needs ? Look.amber : Look.soft).lineLimit(1) }
                            Spacer(minLength: 0)
                        }.padding(.leading, 18).padding(.trailing, 12).frame(height: 68)
                    }.buttonStyle(Row())
                }
            }.padding(.horizontal, 8).padding(.top, 14)
            HStack(spacing: 10) {
                Button(gate.shut ? "Open the gate" : "Shut the gate") { Task { await desk.setShut(!gate.shut) } }.buttonStyle(Quiet())
                Button("Open MacBridge", action: open).buttonStyle(Main())
            }.lineLimit(1).padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 18)
        }.frame(width: 360).background(Look.night).preferredColorScheme(.dark)
    }
}
/// The small scene on top of the menu bar panel.
struct Moonrise: View {
    let shut: Bool, bar: Bool
    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(hex: "#F0E9FF"), Color(hex: "#C6AFFB")], startPoint: .top, endPoint: .bottom))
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
