import AppKit
import Bridge
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: History

struct HistoryPage: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    @State private var picked: UUID?
    @State private var say: [String: Bool] = [:]
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var only: String?             // one agent
    @State private var found: [Deed] = []        // another day, or what a search found
    @State private var choosing = false
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var looking: Bool { !desk.words.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Repeats of the same thing share an id, so only the newest of each is shown.
    private var today: [Deed] { var seen = Set<UUID>(); return gate.deeds.reversed().filter { Calendar.current.isDateInToday($0.at) && seen.insert($0.id).inserted } }
    var body: some View {
        let all = looking || !isToday ? found : today, list = only.map { n in all.filter { $0.agent == n } } ?? all, one = list.first { $0.id == picked } ?? list.first
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 0) {
                Text(gate.asks.isEmpty ? "All caught up" : gate.asks.count == 1 ? "One thing waits for you" : "\([2: "Two", 3: "Three", 4: "Four", 5: "Five"][gate.asks.count] ?? "\(gate.asks.count)") things wait for you").type(34, .medium)
                Text(awayWords).aside().padding(.top, 4)
                VStack(spacing: 8) { ForEach(gate.asks) { held($0) } }.padding(.top, gate.asks.isEmpty ? 0 : 18)
                if !gate.asks.isEmpty, gate.asks.allSatisfy({ say[$0.id] != nil }) {
                    let yes = gate.asks.filter { say[$0.id] == true }.count
                    Button(yes == 0 ? "Send my answers" : "Allow \(yes) with Touch ID") { Task { await send(yes) } }.buttonStyle(Main()).padding(.top, 12)
                }
                Text(looking ? "What you're looking for" : isToday ? "What happened today" : Calendar.current.isDateInYesterday(day) ? "What happened yesterday" : "What happened on \(day.formatted(.dateTime.day().month(.wide)))").type(20, .medium).padding(.top, 24)
                HStack(spacing: 8) {
                    pill("Today", isToday && !looking) { go(.now) }
                    pill("Yesterday", Calendar.current.isDateInYesterday(day) && !looking) { go(.now.addingTimeInterval(-86_400)) }
                    pill(isToday || Calendar.current.isDateInYesterday(day) ? "Another day" : day.short, !isToday && !Calendar.current.isDateInYesterday(day) && !looking) { choosing = true }
                        .popover(isPresented: $choosing, arrowEdge: .bottom) {
                            DatePicker("Day", selection: Binding { day } set: { go($0); choosing = false }, in: (gate.days().last ?? .now)...(.now), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().padding(16)
                        }
                    Spacer()
                    Field(hint: "Search every day", text: Bindable(desk).words, height: 38).frame(width: 230)
                }.padding(.top, 10)
                let who = all.reduce(into: [String]()) { if !$0.contains($1.agent) { $0.append($1.agent) } }
                if who.count > 1 || only != nil {
                    ScrollView(.horizontal) { HStack(spacing: 14) { ForEach(who, id: \.self) { n in
                        Button { only = only == n ? nil : n } label: { HStack(spacing: 10) { Coin(agent: person(n), size: 26, gap: 2, ring: 2).padding(4); Text(n).type(14, .medium, only == n ? Look.ink : Look.soft) }.padding(.trailing, 12).padding(.leading, 4).frame(height: 40) }.buttonStyle(Row(on: only == n, corner: 20))
                    } } }.scrollIndicators(.never).padding(.top, 8)
                }
                if list.isEmpty { Text(looking ? "Nothing like that." : isToday ? "Nothing yet. Everything your agents do shows up here." : "Nothing on that day.").aside().padding(.top, 14) }
                ScrollView { LazyVStack(spacing: 2) { ForEach(list) { row($0, on: $0.id == one?.id) } }.padding(.bottom, 24) }.padding(.horizontal, -14).padding(.top, 8).scrollIndicators(.never)
            }.frame(width: 620, alignment: .leading)
            if let one { detail(one, list) }
        }.padding(.leading, 40).padding(.top, 76).frame(width: 1180, height: 760, alignment: .topLeading)
            .task(id: "\(day) \(desk.words)") {
                guard looking || !isToday else { found = []; return }
                if looking { try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return } }
                let g = gate, w = desk.words, d = day, search = looking
                let r = await Task.detached { search ? g.search(w) : g.day(d) }.value
                if !Task.isCancelled { found = r }
            }
    }
    private func go(_ d: Date) { day = Calendar.current.startOfDay(for: d); desk.words = ""; only = nil; picked = nil }
    private func pill(_ name: String, _ on: Bool, _ act: @escaping () -> Void) -> some View { Button(name, action: act).buttonStyle(Quiet(height: 38, wide: false, fill: on ? Look.moon : Look.button, color: on ? Look.onMoon : Look.ink)).accessibilityAddTraits(on ? .isSelected : []) }
    private func person(_ n: String) -> Agent { gate.agent(n) ?? .init(name: n, role: n == "MacBridge" ? "The gate itself" : "Not on the team any more", group: "", color: "#948DAA") }
    private var awayWords: String {
        if let from = gate.awayFrom, let to = gate.backAt, to.timeIntervalSince(from) > 600 { return "You were away from \(clock(from)) to \(clock(to)). Nothing risky ran without you." }
        return gate.asks.isEmpty ? "Nothing needs you." : "Nothing has changed yet."
    }
    private func send(_ yes: Int) async {
        let list = gate.asks
        if yes > 0 { guard await desk.touch("allow \(yes) \(yes == 1 ? "request" : "requests")") else { return } }
        for a in list { gate.answer(a, say[a.id] == true ? .yes : .no) }
        say = [:]
    }
    private func held(_ a: Ask) -> some View {
        HStack(spacing: 18) {
            Coin(agent: gate.face(a.agent), size: 50)
            VStack(alignment: .leading, spacing: 1) { Text(a.title.prefix(1).uppercased() + a.title.dropFirst()).type(16, .medium).lineLimit(1); Text(a.plain.isEmpty ? a.note : a.plain).small().lineLimit(1) }.help(a.whole)
            Spacer(minLength: 0)
            HStack(spacing: 6) { ForEach([true, false], id: \.self) { v in
                let on = say[a.id] == v
                Button(v ? "Yes" : "No") { say[a.id] = on ? nil : v }.buttonStyle(Quiet(height: 40, wide: false, fill: on ? Look.moon : Look.lilac.opacity(0.1), color: on ? Look.onMoon : Look.ink)).accessibilityAddTraits(on ? .isSelected : [])
            } }
        }.padding(.vertical, 13).padding(.leading, 20).padding(.trailing, 14).background(Look.raised, in: .rect(cornerRadius: 18))
    }
    private func row(_ d: Deed, on: Bool) -> some View {
        Button { picked = d.id } label: {
            HStack(spacing: 16) {
                Text(looking ? d.at.short : d.at.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())).small(Look.quiet).monospacedDigit().lineLimit(1).frame(width: 52, alignment: .leading)
                Coin(agent: person(d.agent), size: 40, gap: 2, ring: 2)
                Text("\(Text(d.agent).font(Look.font(15, .bold))) \(d.what + (d.count > 1 ? ", \(d.count) times" : ""))").type(15).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).frame(height: 62)
        }.buttonStyle(Row(on: on))
    }
    private func detail(_ d: Deed, _ list: [Deed]) -> some View {
        let a = person(d.agent), n = list.filter { $0.agent == d.agent }.reduce(0) { $0 + $1.count }
        return VStack(alignment: .leading, spacing: 0) {
            Coin(agent: a, size: 148, gap: 5, ring: 4).padding(9)
            Text(a.name).type(26, .medium).padding(.top, 16)
            Text(a.role).aside()
            Text(d.what.prefix(1).uppercased() + d.what.dropFirst()).type(17).padding(.top, 18)
            if !d.detail.isEmpty { Text(d.detail).aside(Color(hex: "#C9C2DA")).textSelection(.enabled).lineLimit(9).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(Color(hex: a.color).opacity(0.7)).frame(width: 3) }.padding(.top, 14) }
            Text(looking ? d.at.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) : "\(n) \(n == 1 ? "thing" : "things") done \(Calendar.current.isDateInToday(d.at) ? "today" : "that day").").small().padding(.top, 14)
        }.padding(.init(top: 26, leading: 26, bottom: 28, trailing: 32)).frame(width: 420, alignment: .leading)
            .background(alignment: .top) { Sand(agent: a).id(a.name).frame(height: 200) }.background(Look.panel, in: .rect(cornerRadius: 26)).clipShape(.rect(cornerRadius: 26))
    }
}

// MARK: Team

struct TeamPage: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    @State private var said: String?
    // Dragging a person or a group. The others make room while it moves, and it's only saved when it's let go.
    private struct Move: Equatable { var person: Agent.ID? = nil, group: String? = nil, at: CGPoint, grip: CGSize }
    private struct Aim: Equatable { var group: String? = nil, before: String? }
    @GestureState private var holding = false          // lets go by itself, also when macOS takes the drag away
    @State private var move: Move?
    @State private var aim: Aim?
    @State private var moved = Date.distantPast
    @State private var tiles: [Agent.ID: CGRect] = [:]
    @State private var labels: [String: CGRect] = [:]

    /// The team as it would be if the owner let go now.
    private var shown: [(name: String, people: [Agent])] {
        var all = gate.groups.map { g in (name: g, people: gate.team.filter { $0.group == g }) }
        guard let move, let aim else { return all }
        if let id = move.person, let a = gate.team.first(where: { $0.id == id }), let to = aim.group {
            for i in all.indices { all[i].people.removeAll { $0.id == id } }
            if let i = all.firstIndex(where: { $0.name == to }) { all[i].people.insert(a, at: aim.before.flatMap { b in all[i].people.firstIndex { $0.id == b } } ?? all[i].people.count) }
        } else if let g = move.group, let i = all.firstIndex(where: { $0.name == g }) {
            let row = all.remove(at: i); all.insert(row, at: aim.before.flatMap { b in all.firstIndex { $0.name == b } } ?? all.count)
        }
        return all
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Your team").type(34, .medium)
                if let said { Text(said).aside().lineLimit(2).padding(.leading, 16) } else if gate.team.count > 1, gate.twins == nil { Text("Drag people and groups to where you want them.").aside(Look.quiet).padding(.leading, 16).padding(.top, 8) }
                Spacer()
                if !gate.team.isEmpty { Button("Add photos", action: addPhotos).buttonStyle(Quiet(height: 40, wide: false, fill: .clear)) }
                Button("Add an agent") { desk.card = Agent(name: "", role: "", group: gate.groups.last ?? "Agents", color: Gate.colors.first { c in !gate.team.contains { $0.color == c } } ?? Gate.colors[0]) }.buttonStyle(Quiet.small)
            }.frame(width: 1100)
            if gate.team.isEmpty { Text("Nobody yet. Add an agent, then connect its app. You'll say yes once with Touch ID, and that's it.").type(16, .regular, Look.soft).padding(.top, 14) }
            if let d = gate.twins { same(d) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(shown, id: \.name) { g in
                        HStack(alignment: .top, spacing: 0) {
                            Text(g.name).type(17, .medium, Look.soft).lineLimit(2).frame(width: 150, alignment: .leading).padding(.vertical, 12).contentShape(.rect).pointerStyle(.grabIdle).help("Drag to move this group").padding(.top, 42)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("team")) } action: { labels[g.name] = $0 }
                                .accessibilityAction(named: "Move up") { step(g.name, -1) }.accessibilityAction(named: "Move down") { step(g.name, 1) }
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(176), spacing: 12, alignment: .top), count: 5), alignment: .leading, spacing: 20) {
                                ForEach(g.people) { a in person(a).opacity(move?.person == a.id ? 0.18 : 1).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("team")) } action: { tiles[a.id] = $0 } }
                            }.frame(minHeight: 176, alignment: .top)
                        }.opacity(move?.group == g.name ? 0.3 : 1)
                    }
                }
                .padding(.top, 14).padding(.bottom, 24).frame(width: 1100, alignment: .topLeading).contentShape(.rect)
                .overlay(alignment: .topLeading) { flying }
                .coordinateSpace(.named("team")).simultaneousGesture(DragGesture(minimumDistance: 7, coordinateSpace: .named("team")).updating($holding) { _, h, _ in h = true }.onChanged(drag).onEnded { _ in drop() })
                .animation(Look.settle, value: aim)
            }.scrollIndicators(.never).scrollDisabled(move != nil).onChange(of: holding) { _, on in if !on { move = nil; aim = nil } }
        }
        .padding(.leading, 40).padding(.top, 68).frame(width: 1180, height: 760, alignment: .topLeading)
        .sheet(item: Bindable(desk).card) { AgentCard(agent: $0, id: $0.id, isNew: $0.name.isEmpty) }
    }

    // MARK: Dragging

    /// What's in the owner's hand.
    @ViewBuilder private var flying: some View {
        if let m = move {
            Group {
                if let id = m.person, let a = gate.team.first(where: { $0.id == id }) { face(a).background(Look.raised, in: .rect(cornerRadius: 20)) }
                else if let g = m.group { Text(g).type(17, .medium).padding(.horizontal, 16).frame(height: 44).background(Look.raised, in: .rect(cornerRadius: 14)) }
            }.fixedSize().shadow(color: .black.opacity(0.5), radius: 18, y: 8).offset(x: m.at.x - m.grip.width, y: m.at.y - m.grip.height).allowsHitTesting(false)
        }
    }
    private func drag(_ d: DragGesture.Value) {
        if move == nil {
            let s = d.startLocation
            if let (id, r) = tiles.first(where: { t, r in r.contains(s) && gate.team.contains { $0.id == t } }) { move = Move(person: id, at: d.location, grip: CGSize(width: s.x - r.minX, height: s.y - r.minY)) }
            else if let (g, r) = labels.first(where: { g, r in r.contains(s) && gate.groups.contains(g) }) { move = Move(group: g, at: d.location, grip: CGSize(width: s.x - r.minX + 16, height: 22)) }
            else { return }
        }
        move?.at = d.location
        guard let m = move else { return }
        if m.person != nil {
            // The row under the pointer, then the first face to the right of it on that line.
            let rows = gate.groups.compactMap { g in labels[g].map { (g, $0.minY - 42) } }
            guard let row = rows.last(where: { d.location.y >= $0.1 }) ?? rows.first else { return }
            let there = gate.team.filter { $0.group == row.0 && $0.id != m.person }.compactMap { a in tiles[a.id].map { (a.id, $0) } }
            let next = there.sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }.first { _, r in d.location.y < r.minY || d.location.y <= r.maxY && d.location.x < r.midX }
            let new = Aim(group: row.0, before: next?.0); if new != aim { aim = new }
        } else {
            let rest = gate.groups.filter { $0 != m.group }.compactMap { g in labels[g].map { (g, $0.midY) } }.sorted { $0.1 < $1.1 }
            let new = Aim(before: rest.first { d.location.y < $0.1 }?.0); if new != aim { aim = new }
        }
    }
    private func drop() {
        defer { move = nil; aim = nil }
        guard let m = move, let aim else { return }
        moved = .now
        if let id = m.person, let g = aim.group { gate.place(id, in: g, before: aim.before) } else if let g = m.group { gate.placeGroup(g, before: aim.before) }
        tiles = tiles.filter { t in gate.team.contains { $0.id == t.key } }
    }
    /// The same without a pointer.
    private func step(_ g: String, _ by: Int) {
        let all = gate.groups; guard let i = all.firstIndex(of: g), all.indices.contains(i + by) else { return }
        if by < 0 { gate.placeGroup(g, before: all[i - 1]) } else { gate.placeGroup(g, before: i + 2 < all.count ? all[i + 2] : nil) }
    }

    // MARK: Two cards for one agent

    private func same(_ d: Gate.Twins) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) { Coin(agent: d.into, size: 40, gap: 2, ring: 2); Coin(agent: d.from, size: 40, gap: 2, ring: 2).padding(.leading, 8) }.padding(.leading, 4)
            Text("\(d.from.name) and \(d.into.name) come in through the same app. Are they one agent?").type(15).padding(.leading, 6)
            Spacer()
            Button("Keep both") { gate.keepApart(d) }.buttonStyle(Quiet(height: 40, wide: false, fill: .clear))
            Button("Merge into \(d.into.name)") { Task { await desk.loosen("merge \(d.from.name) into \(d.into.name)") { gate.merge(d.from.id, into: d.into.id); said = "\(d.from.name) is \(d.into.name) now." } } }.buttonStyle(Quiet(height: 40, wide: false, fill: Look.lilac.opacity(0.16)))
        }.padding(.horizontal, 18).frame(width: 1100, height: 72).background(Look.panel, in: .rect(cornerRadius: 18)).padding(.top, 14)
    }

    /// A folder or a few pictures at once. The file names say who's who.
    private func addPhotos() {
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.allowsMultipleSelection = true; o.allowedContentTypes = [.image]; o.prompt = "Add"; o.message = "Pick a folder of pictures named after your agents, such as ada.png"
        guard o.runModal() == .OK else { return }
        let files = o.urls.flatMap { u in u.hasDirectoryPath ? ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []) : [u] }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        said = "Adding…"
        Task {
            try? await Task.sleep(for: .milliseconds(50))      // so "Adding…" shows first
            said = Photos.add(files, gate)
        }
    }
    private func person(_ a: Agent) -> some View {
        Button { if move == nil, moved.timeIntervalSinceNow < -0.4 { desk.card = a } } label: { face(a) }.buttonStyle(Row(corner: 20))
        .dropDestination(for: Data.self) { d, _ in
            guard let i = d.first.flatMap(NSImage.init(data:)), let n = Photos.keep(i, gate) else { return false }
            gate.change(a.id) { $0.photo = n }; return true
        }
    }
    private func face(_ a: Agent) -> some View {
        VStack(spacing: 0) {
            Coin(agent: a, size: 108, gap: 5, ring: 4).padding(9)
            Text(a.name).type(17, .medium).padding(.top, 5)
            Text(a.role).small().multilineTextAlignment(.center).lineLimit(2)
            if let left = gate.trumpLeft(a.id) { Text("Trump card, \(Int(left / 60) + 1) min").small(Look.amber) }
            else if a.isDeveloper { Text("Developer").small(Look.moon) }
            if a.resting { Text("Paused").small(Look.amber) } else if !a.makers.isEmpty { Text("Has a way in").small(Look.lilac) }
        }.frame(width: 176).padding(.top, 6).padding(.bottom, 10)
    }
}

/// A box to type in. It's darker than what's around it and has a thin edge, so it doesn't look like a button.
struct Field: View {
    let hint: String
    @Binding var text: String
    var height: CGFloat = 42
    var body: some View {
        TextField(hint, text: $text).textFieldStyle(.plain).type(height < 40 ? 15 : 16).padding(.horizontal, 14).frame(height: height)
            .background(Look.night, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.lilac.opacity(0.2)) }
    }
}

/// One agent: its photo, its colour, and how it connects.
struct AgentCard: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk; @Environment(\.dismiss) private var dismiss
    @State var agent: Agent          // what the card shows, saved with Done
    @State var id: Agent.ID
    let isNew: Bool
    @State private var said: String?
    @State private var trumpSaid: String?
    private var now: Agent { gate.team.first { $0.id == id } ?? agent }
    private var taken: Bool { gate.taken(agent.trimmed.name, except: isNew ? nil : id) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 30) {
                VStack(spacing: 14) {
                    Button(action: choose) { Coin(agent: agent, size: 136, gap: 5, ring: 4).padding(9) }.buttonStyle(.plain).focusEffectDisabled().pressable().accessibilityLabel("Choose a photo")
                        .dropDestination(for: Data.self) { d, _ -> Bool in d.first.flatMap(NSImage.init(data:)).map { set($0) } ?? false }
                    Text(agent.photo == nil ? "Drop a photo on the circle, or press it." : "Press the photo to change it.").type(13, .regular, Look.soft).multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true).frame(width: 154)
                }.padding(.top, -58)
                VStack(alignment: .leading, spacing: 11) {
                    labelled("Name", "Ada", $agent.name); HStack(spacing: 12) { labelled("Platform", "Claude", $agent.role); labelled("Group", "Developers", $agent.group) }
                    if taken { Text("There's already a \(agent.trimmed.name). Each agent needs its own name.").small(Look.amber) }
                }
            }.padding(.top, 94)
            HStack(spacing: 10) {
                ForEach(Gate.colors, id: \.self) { c in
                    Button { agent.color = c } label: { Circle().fill(Color(hex: c)).frame(width: 24, height: 24).overlay { if agent.color == c { Circle().strokeBorder(Look.ink, lineWidth: 2).padding(-5) } }.padding(3) }.buttonStyle(.plain).pressable().accessibilityLabel("Colour \(c)")
                }
            }.padding(.top, 14)
            // The card always fits inside the window. When there's more, it scrolls and fades out at the bottom.
            if !isNew { ViewThatFits(in: .vertical) { more; ScrollView { more.padding(.bottom, 26) }.scrollIndicators(.visible).mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 30) } } }.frame(maxHeight: 376).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 10) { Button("Cancel") { dismiss() }.buttonStyle(Quiet()); Button(isNew ? "Add" : "Done") { done() }.buttonStyle(Main()).disabled(agent.trimmed.name.isEmpty || taken) }.padding(.top, 20)
        }.padding(.horizontal, 32).padding(.bottom, 26).frame(width: 640).background(alignment: .top) { Sand(agent: agent).frame(height: 100) }.background(Look.night).preferredColorScheme(.dark)
    }
    /// Everything about an agent that's already on the team.
    private var more: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ways in").type(17, .medium).padding(.top, 16)
            if now.makers.isEmpty { Text("Pick the app it lives in. The first time it knocks, you say yes with Touch ID.").small().padding(.top, 2) }
            ForEach(now.makers, id: \.mark) { m in
                HStack(spacing: 10) { Text(m.words).type(15).lineLimit(1); Text(m.last.map { "used \(day($0))" } ?? "").small(Look.quiet).lineLimit(1); Spacer(); Button("Remove") { gate.change(id) { $0.makers.removeAll { $0.mark == m.mark } } }.buttonStyle(Link()) }.frame(height: 28)
            }
            if let also = now.also, !also.isEmpty { Text("Still answers to \(also.joined(separator: ", ")).").small().padding(.top, 2) }
            HStack(spacing: 8) { ForEach(Connector.all) { c in Button(c.name) { connect(c) }.buttonStyle(Quiet.small).disabled(!c.isHere).opacity(c.isHere ? 1 : 0.4).help(c.isHere ? "Connect \(c.name)" : "\(c.name) isn't on this Mac") } }.padding(.top, 10)
            if let said { Text(said).small(Look.lilac).padding(.top, 10).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if !now.apps.isEmpty {
                HStack { Text("May use \(now.apps.compactMap(appName).joined(separator: ", "))").small().lineLimit(2); Spacer(); Button("Take back") { gate.change(id) { $0.apps = [] } }.buttonStyle(Link()) }.padding(.top, 10)
            }
            Text("What it may do").type(17, .medium).padding(.top, 16).padding(.bottom, 8)
            Controls(agent: now)
            trump.padding(.top, 12)
        }.padding(.bottom, 2)
    }
    /// Your finger here and then your face on the phone, or it doesn't count.
    @ViewBuilder private var trump: some View {
        if Agent.isDevelopers(now.group) { Text(now.isDeveloper ? "A developer: it may work on MacBridge itself." : "In your developers group. It needs one Touch ID the first time it works on MacBridge itself.").small().fixedSize(horizontal: false, vertical: true) }
        else if let left = gate.trumpLeft(id) { HStack { Text("Holds your trump card for \(Int(left / 60) + 1) more min.").aside(Look.amber); Spacer(); Button("Take it back") { gate.endTrump(id) }.buttonStyle(Link()) } }
        else if gate.trump?.agent == now.name { HStack { Text("Now say yes on your \(gate.phones.first?.name ?? "phone") with Face ID.").aside(Look.amber); Spacer(); Button("Cancel") { gate.trump.map { gate.answer($0, .stopped) } }.buttonStyle(Link()) } }
        else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button("Give the trump card") { Task { await desk.loosen("give \(now.name) your trump card") { trumpSaid = nil; Task { trumpSaid = await gate.giveTrump(id) } } } }.buttonStyle(Link())
                Text(trumpSaid ?? "One hour in MacBridge's own folders. Your finger here, then your face on your phone.").small(trumpSaid == nil ? Look.soft : Look.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func day(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInYesterday(d) ? "yesterday" : d.short }
    private func done() {
        let a = agent.trimmed, old = now.name, web = now.makers.contains(where: \.isWeb)
        if isNew { gate.update(a); return dismiss() }
        gate.change(id) { $0.name = a.name; $0.role = a.role; $0.group = a.group; $0.color = a.color; $0.photo = a.photo }
        agent = a; id = a.id
        guard a.name != old else { return dismiss() }
        // Its app still says the old name when it knocks, so change it there too.
        let apps = Connector.all.filter { $0.agent() == old }; apps.forEach(connect)
        if web { said = [said, "Tell \(a.name) its new name. It says its own name when it comes in over the internet."].compactMap(\.self).joined(separator: " ") }
        if said == nil { dismiss() }
    }
    private func labelled(_ name: String, _ hint: String, _ to: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(name).small().padding(.leading, 2); Field(hint: hint, text: to).accessibilityLabel(name) }
    }
    private func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]
        if p.runModal() == .OK, let u = p.url, let i = NSImage(contentsOf: u) { _ = set(i) }
    }
    private func set(_ i: NSImage) -> Bool { guard let n = Photos.keep(i, gate) else { return false }; agent.photo = n; return true }
    private func appName(_ id: String) -> String? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent }
    private func connect(_ c: Connector) {
        do { try c.connect(agent.name, keep: gate.keep(for: "MacBridge")); said = "Done. Quit \(c.name) and open it again, then tell \(agent.name) to use MacBridge." }
        catch { said = (error as? Refusal)?.description ?? error.localizedDescription }
    }
}
extension Agent { var trimmed: Agent { var a = self; a.name = name.trimmingCharacters(in: .whitespaces); a.group = group.trimmingCharacters(in: .whitespaces).isEmpty ? "Agents" : group.trimmingCharacters(in: .whitespaces); return a } }

// MARK: Setup

struct SetupPage: View {
    @Environment(Gate.self) private var gate
    @State private var login = SMAppService.mainApp.status == .enabled
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            ScrollView { VStack(alignment: .leading, spacing: 0) {
                Text("Setup").type(34, .medium)
                HStack(alignment: .top, spacing: 60) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("What your Mac lets MacBridge do").type(17, .medium, Look.soft).padding(.bottom, 4)
                        line("See your apps", "So agents can look at a window", CGPreflightScreenCaptureAccess() && gate.settings.noSeeing != true) { on in
                            flip("let agents see your apps", \.noSeeing, on)
                            if on, !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess(); settings("Privacy_ScreenCapture") }
                        }
                        line("Press buttons in apps", "So agents can use them for you", AXIsProcessTrusted() && gate.settings.noPressing != true) { on in
                            flip("let agents use your apps", \.noPressing, on)
                            if on, !AXIsProcessTrusted() { ask(); settings("Privacy_Accessibility") }
                        }
                        line("Open when you log in", "So agents always find the gate", login) { on in
                            if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                            login = SMAppService.mainApp.status == .enabled
                        }
                        VStack(alignment: .leading, spacing: 8) { internet }.padding(.top, 22)
                        if !asides.isEmpty { VStack(alignment: .leading, spacing: 6) { around }.padding(.top, 22) }
                        VersionPart().padding(.top, 22)
                    }.frame(width: 520)
                    VStack(alignment: .leading, spacing: 8) {
                        Folders(title: "Agents work freely in", guards: false, add: "Add a folder", list: gate.settings.work) { l in var s = gate.settings; s.work = l; gate.change(s) }
                        Folders(title: "Always ask before a change in", add: "Guard a folder", list: gate.settings.guarded.map(\.path)) { l in
                            var s = gate.settings; let was = s.guarded
                            s.guarded = l.map { p in was.first { $0.path == p } ?? .init(path: p, label: "your \((p as NSString).lastPathComponent)") }; gate.change(s)
                        }.padding(.top, 22)
                        Folders(title: "Only for developers", about: "MacBridge's own code and builds. Nobody else can even look, unless you give them the trump card.", add: "Close a folder", list: gate.settings.own ?? []) { l in var s = gate.settings; s.own = l; gate.change(s) }.padding(.top, 22)
                        trash.padding(.top, 22)
                        VStack(alignment: .leading, spacing: 6) { phone }.padding(.top, 22)
                    }.frame(width: 520, alignment: .leading)
                }.padding(.top, 26)
            }.padding(.leading, 40).padding(.top, 16).padding(.bottom, 40).frame(width: 1180, alignment: .topLeading) }.scrollIndicators(.never)
                .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16); Rectangle() } }.padding(.top, 52).frame(width: 1180, height: 760)
        }.task { while !Task.isCancelled { asides = gate.asides; try? await Task.sleep(for: .seconds(5)) } }
    }
    /// Where old versions go: the Mac's own Trash, or a folder.
    private var trash: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Replaced and deleted files").type(17, .medium, Look.soft)
            HStack {
                Text(gate.settings.usesMacTrash ? "Go to the Trash" : gate.settings.trash).type(15).lineLimit(1).truncationMode(.middle); Spacer()
                if !gate.settings.usesMacTrash { Button("Use the Trash") { move(Bridge.Settings.macTrash) }.buttonStyle(Link()) }
                Button("Pick a folder") {
                    let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true
                    if o.runModal() == .OK, let u = o.url { move((u.path as NSString).abbreviatingWithTildeInPath) }
                }.buttonStyle(Link(color: Look.soft))
            }
            Text("MacBridge clears what it put there after 30 days. Everything else stays.").small()
        }
    }
    private func move(_ to: String) { Task { await desk.loosen("change where old versions go") { var s = gate.settings; if !s.usesMacTrash { s.oldTrash = s.trash }; s.trash = to; gate.change(s) } } }
    @State private var adding = false
    /// The owner's phones, which can say yes when the owner is out.
    @ViewBuilder private var phone: some View {
        Text("Your phone").type(17, .medium, Look.soft)
        ForEach(gate.phones) { p in HStack { Text(p.name).type(15); Text("since \(p.made.short)").small(); Spacer(); Button("Remove") { gate.remove(p) }.buttonStyle(Link(color: Look.soft)) } }
        if gate.settings.address == nil { Text("It can say yes for you when you're out, once you have an address.").small() }
        else if gate.reached, !gate.takesPhones { Text("Your address needs its update first: run scripts/address.sh again.").small(Look.amber) }
        else {
            if gate.phones.isEmpty { Text("It buzzes when an agent needs a yes and you're not here. You answer with Face ID.").small() }
            Button("Add a phone") { Task { await desk.loosen("let a phone ask to join") { gate.expectPhone(true); adding = true } } }.buttonStyle(Link()).disabled(!gate.reached).opacity(gate.reached ? 1 : 0.4)
                .sheet(isPresented: $adding) { AddPhone() }
        }
    }
    @State private var asides: [Aside] = []
    /// AI apps with a terminal of their own. What they do there never comes past the gate, so the owner should know.
    @ViewBuilder private var around: some View {
        Text("Apps that can also go around MacBridge").type(17, .medium, Look.soft)
        ForEach(asides) { a in
            HStack(spacing: 10) { Text(a.name).type(15); Text(a.can).small().lineLimit(1); Spacer(); if a.how != nil { Button(desk.aside == a.name ? "Hide" : "How to stop it") { desk.aside = desk.aside == a.name ? nil : a.name }.buttonStyle(Link(color: Look.soft)) } }
            if desk.aside == a.name, let how = a.how { Text(how).small().textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4) }
        }
        if asides.contains(where: { $0.how != nil }) { Text("They have a terminal of their own, and MacBridge can't see it. One of your developers can close it for you.").small().fixedSize(horizontal: false, vertical: true) }
    }
    @State private var typed = ""
    /// For agents that don't live on this Mac: the address, who's connected, and letting somebody new in.
    @ViewBuilder private var internet: some View {
        Text("Agents from the internet").type(17, .medium, Look.soft).padding(.bottom, 4)
        if let address = gate.settings.address {
            let link = "https://\(address)/mcp"
            HStack {
                if let until = gate.expecting, until > .now {
                    VStack(alignment: .leading, spacing: 1) { Text(link).type(16, .medium).textSelection(.enabled); Text("Paste it in the app's connector settings. \(Int(until.timeIntervalSinceNow / 60) + 1) min left.").small(Look.amber) }
                    Spacer(); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }.buttonStyle(Quiet.lit)
                } else {
                    VStack(alignment: .leading, spacing: 1) { Text(address).type(16, .medium).lineLimit(1); Text(gate.reached ? "Online" : "Can't reach it right now").small(gate.reached ? Look.soft : Look.amber) }
                    Spacer(); Button("Connect an agent") { Task { await desk.loosen("let a new app ask to connect") { gate.expect(10) } } }.buttonStyle(Quiet.lit).disabled(!gate.reached).opacity(gate.reached ? 1 : 0.4)
                }
            }.plate()
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 2) {
                ForEach(gate.links) { l in HStack { Text(l.app).type(15).lineLimit(1); Text(l.made.short).small().fixedSize(); Spacer(); Button("Remove") { gate.remove(l) }.buttonStyle(Link(color: Look.soft)) } }
            }.padding(.horizontal, 20).padding(.top, 4)
        } else {
            HStack {
                TextField("Your address, such as macbridge.example.com", text: $typed).textFieldStyle(.plain).type(16)
                Button("Use it") { let a = typed.lowercased().replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ")); Task { await desk.loosen("let agents knock at \(a)") { var s = gate.settings; s.address = a; gate.change(s) } } }
                    .buttonStyle(Quiet.lit).disabled(!typed.contains(".")).opacity(typed.contains(".") ? 1 : 0.4)
            }.plate()
            Text("Only for agents like ChatGPT, Claude and Grok on the web. The README says how to make an address.").small().fixedSize(horizontal: false, vertical: true).padding(.leading, 20).padding(.top, 2)
        }
    }
    private func ask() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    private func settings(_ p: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(p)")!) }
    /// Off works at once. On again opens the gate wider, so it needs a finger.
    private func flip(_ what: String, _ off: WritableKeyPath<Bridge.Settings, Bool?>, _ on: Bool) {
        var s = gate.settings
        if !on { s[keyPath: off] = true; gate.change(s) } else if s[keyPath: off] == true { s[keyPath: off] = nil; Task { await desk.loosen(what) { gate.change(s) } } }
    }
    private func line(_ name: String, _ why: String, _ on: Bool, _ turn: @escaping (Bool) -> Void) -> some View {
        // The whole row is the switch, not only its right end.
        Button { turn(!on) } label: { HStack { VStack(alignment: .leading, spacing: 1) { Text(name).type(16, .medium); Text(why).small() }; Spacer(); Toggle(name, isOn: Binding { on } set: { turn($0) }).toggleStyle(Switch()).labelsHidden() }
            .padding(.leading, 20).padding(.trailing, 15).frame(height: 76) }.buttonStyle(Row(corner: 18)).background(Look.panel, in: .rect(cornerRadius: 18))
    }
    @Environment(Desk.self) private var desk
}

/// A list of folders. Pick one in Finder, or type it. Every change here needs a finger, because it decides where agents may go.
private struct Folders: View {
    @Environment(Desk.self) private var desk; @Environment(Gate.self) private var gate
    let title: String; var about = "", guards = true; let add: String, list: [String], save: ([String]) -> Void
    @State private var at: Int?          // the one being typed. The list's own length means a new one
    @State private var typed = ""
    @State private var wrong = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).type(17, .medium, Look.soft)
            if !about.isEmpty { Text(about).small().fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(list.enumerated()), id: \.offset) { i, p in
                if at == i { box } else {
                    HStack(spacing: 16) { Text(shown(p)).type(15).lineLimit(1).truncationMode(.middle); Spacer(); Button("Change") { typed = shown(p); wrong = false; at = i }.buttonStyle(Link(color: Look.soft)); Button("Remove") { change { $0.remove(at: i) } }.buttonStyle(Link(color: Look.soft)) }
                    switch gate.spot(p) {
                    case .there: EmptyView()
                    case .gone: if guards { Text("This folder isn't there any more, so nothing is guarded").small(Look.amber) }
                    case .shortcut(let to): HStack { Text("Only a shortcut now").small(Look.amber); Button("Use \(shown(to))") { change { $0[i] = to } }.buttonStyle(Link()).lineLimit(1).truncationMode(.middle) }
                    }
                }
            }
            if at == list.count { box }
            HStack(spacing: 20) {
                Button(add) {
                    let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false
                    if o.runModal() == .OK, let u = o.url { change { $0.append((u.path as NSString).abbreviatingWithTildeInPath) } }
                }.buttonStyle(Link())
                if at == nil { Button("Type it") { typed = "~/"; wrong = false; at = list.count }.buttonStyle(Link()) }
            }
        }
    }
    private var box: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 14) { Field(hint: "~/Projects", text: $typed, height: 38).onSubmit(keep); Button("Save", action: keep).buttonStyle(Link()); Button("Cancel") { at = nil }.buttonStyle(Link(color: Look.soft)) }
            if wrong { Text("There's no folder like that. Write [app] for one folder per app, and [their name] where each agent has its own.").small(Look.amber) }
        }
    }
    private func shown(_ p: String) -> String { p.replacingOccurrences(of: "{agent}", with: "[their name]").replacingOccurrences(of: "{app}", with: "[app]") }
    private func keep() {
        var p = typed.trimmingCharacters(in: .whitespaces); while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        let start = (p as NSString).expandingTildeInPath.components(separatedBy: "/[")[0]; var folder: ObjCBool = false
        guard p.hasPrefix("~/") || p.hasPrefix("/"), p.count > 2, FileManager.default.fileExists(atPath: start, isDirectory: &folder), folder.boolValue else { wrong = true; return }
        let new = p.replacingOccurrences(of: "[their name]", with: "{agent}").replacingOccurrences(of: "[app]", with: "{app}"), i = at ?? list.count; at = nil
        if i < list.count, list[i] == new { return }
        change { if i < $0.count { $0[i] = new } else { $0.append(new) } }
    }
    private func change(_ edit: @escaping (inout [String]) -> Void) { Task { await desk.loosen("change where agents may go") { var l = list; edit(&l); save(l) } } }
}

/// Which MacBridge this is, whether there's a newer one, and the way back to the one before.
private struct VersionPart: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    @State private var new: Release.Found?
    @State private var said: String?
    @State private var busy = false
    var body: some View {
        let mine = Desk.version, old = desk.isDemo ? "1.0.6" : Release.before(mine, folder: gate.folder)
        VStack(alignment: .leading, spacing: 8) {
            Text("This version").type(17, .medium, Look.soft).padding(.bottom, 4)
            HStack {
                VStack(alignment: .leading, spacing: 1) { Text(new.map { "MacBridge \($0.version) is ready" } ?? "MacBridge \(mine)").type(16, .medium); Text(said ?? (new == nil ? "Looking for a newer one…" : "You have \(mine). Your team and settings stay.")).small().lineLimit(2) }
                Spacer()
                if let new { Button("Update") { go("update MacBridge to \(new.version)") { _ = try await Release.get(new, folder: gate.folder); return new.version } }.buttonStyle(Quiet.lit).disabled(busy) }
            }.plate()
            if let old { Button("Go back to \(old)") { go("go back to MacBridge \(old)") { old } }.buttonStyle(Link()).disabled(busy).padding(.leading, 20) }
        }.task {
            if desk.isDemo { said = "This is the newest one."; return }
            do { new = try await Release.newer(than: mine); if new == nil { said = "This is the newest one." } } catch { said = "Couldn't look for a newer one right now." }
        }
    }
    private func go(_ what: String, _ get: @escaping () async throws -> String) {
        guard !desk.isDemo else { return }
        Task {
            await desk.loosen(what) {
                busy = true; said = "One moment…"
                Task {
                    do { let v = try await get(); gate.readyFor(v); try Release.swap(to: v, folder: gate.folder); Settle.reopen() }
                    catch { busy = false; said = (error as? Refusal)?.description ?? "That didn't work. Nothing changed." }
                }
            }
        }
    }
}

/// Brings a phone in: a square to point its camera at, and what to do there.
private struct AddPhone: View {
    @Environment(Gate.self) private var gate; @Environment(\.dismiss) private var dismiss
    var body: some View {
        let code = gate.pairing?.code ?? ""
        HStack(spacing: 38) {
            Image(nsImage: Self.square("https://\(gate.settings.address ?? "")/phone?c=\(code)")).resizable().interpolation(.none).frame(width: 214, height: 214).padding(20).background(Color(hex: "#F0E9FF"), in: .rect(cornerRadius: 28))
                .accessibilityLabel("A code for your phone's camera")
            VStack(alignment: .leading, spacing: 0) {
                Text("Add your phone").type(26, .medium).padding(.bottom, 16)
                ForEach(Array(["Point its camera here and open the page.", "Press Share, then Add to Home Screen.", "Open MacBridge from there."].enumerated()), id: \.offset) { i, t in
                    HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(i + 1)").type(16, .medium, Look.lilac); Text(t).type(16).fixedSize(horizontal: false, vertical: true) }.padding(.bottom, 9)
                }
                Text("If it asks for a code: \(code)").small().monospacedDigit().textSelection(.enabled).padding(.top, 4)
                Spacer(minLength: 18)
                Button("Cancel") { gate.expectPhone(false) }.buttonStyle(Quiet())
            }.frame(width: 300)
        }.padding(32).frame(height: 318).background(Look.night).preferredColorScheme(.dark)
            .onChange(of: gate.pairing == nil) { _, gone in if gone { dismiss() } }
    }
    private static func square(_ words: String) -> NSImage {
        let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(words.utf8), "inputCorrectionLevel": "M"])?.outputImage
        let c = f.flatMap { CIFilter(name: "CIFalseColor", parameters: ["inputImage": $0, "inputColor0": CIColor(red: 0.10, green: 0.04, blue: 0.22), "inputColor1": CIColor(red: 0.94, green: 0.91, blue: 1)])?.outputImage }
        guard let c, let g = CIContext().createCGImage(c, from: c.extent) else { return NSImage() }
        return NSImage(cgImage: g, size: .zero)
    }
}
