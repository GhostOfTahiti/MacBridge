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
    var body: some View {
        // Repeats of the same thing share an id, so only the newest of each is shown.
        var seen = Set<UUID>()
        let list = gate.deeds.reversed().filter { seen.insert($0.id).inserted }, one = list.first { $0.id == picked } ?? list.first
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 0) {
                Text(gate.asks.isEmpty ? "All caught up" : gate.asks.count == 1 ? "One thing waits for you" : "\([2: "Two", 3: "Three", 4: "Four", 5: "Five"][gate.asks.count] ?? "\(gate.asks.count)") things wait for you").type(34, .medium)
                Text(awayWords).type(15, .regular, Look.soft).padding(.top, 4)
                if gate.asks.count > 1 { ScrollView { VStack(spacing: 8) { ForEach(gate.asks) { held($0) } } }.scrollIndicators(.visible).frame(maxHeight: 340).fixedSize(horizontal: false, vertical: gate.asks.count < 3 && gate.asks.allSatisfy { !desk.long.contains($0.id) }).padding(.top, 18) }
                else { ForEach(gate.asks) { held($0) }.padding(.top, 18) }
                if !gate.asks.isEmpty, gate.asks.allSatisfy({ say[$0.id] != nil }) {
                    let yes = gate.asks.filter { say[$0.id] == true }.count
                    Button(yes == 0 ? "Send my answers" : "Allow \(yes) with Touch ID") { Task { await send(yes) } }.buttonStyle(Main()).padding(.top, 12)
                }
                Text("What happened today").type(20, .medium).padding(.top, 24).padding(.bottom, 8)
                if list.isEmpty { Text("Nothing yet. Everything your agents do shows up here.").type(15, .regular, Look.soft) }
                ScrollView { LazyVStack(spacing: 2) { ForEach(list) { row($0, on: $0.id == one?.id) } }.padding(.bottom, 24) }.padding(.horizontal, -14).scrollIndicators(.never)
            }.frame(width: 620, alignment: .leading)
            if let one { detail(one) }
        }.padding(.leading, 40).padding(.top, 76).frame(width: 1180, height: 760, alignment: .topLeading)
    }
    private var awayWords: String {
        if let from = gate.awayFrom, let to = gate.backAt, to.timeIntervalSince(from) > 600 { return "You were away from \(clock(from)) to \(clock(to)). Nothing risky ran without you." }
        return gate.asks.isEmpty ? "Nothing needs you." : "Nothing has changed yet."
    }
    private func send(_ yes: Int) async {
        let list = gate.asks
        if yes > 0 { guard await desk.touch("allow \(yes) \(yes == 1 ? "request" : "requests")") else { return } }
        for a in list { gate.answer(a, say[a.id] == true && !desk.unread(a) ? .yes : .no) }
        say = [:]
    }
    private func held(_ a: Ask) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Coin(agent: gate.agent(a.agent) ?? .init(name: a.agent, role: "", group: "", color: "#F0AE55"), size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title.prefix(1).uppercased() + a.title.dropFirst()).type(16, .medium)
                Whole(ask: a, room: 84)
                Text(a.note).type(14, .regular, Look.soft)
                if let w = a.warning { Text(w).type(14, .medium, Look.amber) }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) { ForEach([true, false], id: \.self) { v in
                let on = say[a.id] == v, wait = v && desk.unread(a)
                Button(v ? "Yes" : "No") { say[a.id] = on ? nil : v }.disabled(wait).opacity(wait ? 0.4 : 1).help(wait ? "Scroll down to read it all first" : "").buttonStyle(Quiet(height: 40, wide: false, fill: on ? Look.moon : Look.lilac.opacity(0.1), color: on ? Look.onMoon : Look.ink)).accessibilityAddTraits(on ? .isSelected : [])
            } }
        }.padding(.vertical, 13).padding(.leading, 20).padding(.trailing, 14).background(Look.raised, in: .rect(cornerRadius: 18))
    }
    private func row(_ d: Deed, on: Bool) -> some View {
        Button { picked = d.id } label: {
            HStack(spacing: 16) {
                Text(d.at.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())).type(14, .regular, Look.quiet).monospacedDigit().frame(width: 44, alignment: .leading)
                Coin(agent: gate.agent(d.agent) ?? .init(name: d.agent, role: "", group: "", color: "#948DAA"), size: 34, gap: 2, ring: 2)
                (Text(d.agent).font(.custom("ZenKakuGothicNew-Bold", fixedSize: 15)) + Text(" \(d.what)" + (d.count > 1 ? ", \(d.count) times" : ""))).type(15).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).frame(height: 58)
        }.buttonStyle(Row(on: on))
    }
    private func detail(_ d: Deed) -> some View {
        let a = gate.agent(d.agent) ?? .init(name: d.agent, role: "Not on the team any more", group: "", color: "#948DAA"), n = gate.deeds.filter { $0.agent == d.agent && Calendar.current.isDateInToday($0.at) }.count
        return VStack(alignment: .leading, spacing: 0) {
            Coin(agent: a, size: 148, gap: 5, ring: 4).padding(9)
            Text(a.name).type(26, .medium).padding(.top, 16)
            Text(a.role).type(15, .regular, Look.soft)
            Text(d.what.prefix(1).uppercased() + d.what.dropFirst()).type(17).padding(.top, 18)
            if !d.detail.isEmpty { Text(d.detail).type(15, .regular, Color(hex: "#C9C2DA")).textSelection(.enabled).lineLimit(9).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 13).background(Look.button, in: .rect(cornerRadius: 14)).padding(.top, 12) }
            Text("\(n) \(n == 1 ? "thing" : "things") done today.").type(14, .regular, Look.soft).padding(.top, 14)
        }.padding(.init(top: 26, leading: 26, bottom: 28, trailing: 32)).frame(width: 420, alignment: .leading).background(Look.panel, in: .rect(cornerRadius: 26))
    }
}

// MARK: Team

struct TeamPage: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk
    @State private var editing: Agent?
    @State private var said: String?
    var body: some View {
        let groups = gate.team.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Your team").type(34, .medium); if let said { Text(said).type(15, .regular, Look.soft).lineLimit(2).padding(.leading, 16) }; Spacer()
                if !gate.team.isEmpty { Button("Add photos", action: addPhotos).buttonStyle(Quiet(height: 40, wide: false, fill: .clear)) }
                Button("Add an agent") { editing = Agent(name: "", role: "", group: groups.last ?? "Agents", color: Gate.colors.first { c in !gate.team.contains { $0.color == c } } ?? Gate.colors[0]) }.buttonStyle(Quiet(height: 40, wide: false))
            }.frame(width: 1100)
            if gate.team.isEmpty { Text("Nobody yet. Add an agent, then connect its app. You'll say yes once with Touch ID, and that's it.").type(16, .regular, Look.soft).padding(.top, 14) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(groups, id: \.self) { g in
                        HStack(alignment: .top, spacing: 0) {
                            Text(g).type(17, .medium, Look.soft).frame(width: 150, alignment: .leading).padding(.top, 46)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(168), spacing: 20, alignment: .top), count: 5), alignment: .leading, spacing: 24) { ForEach(gate.team.filter { $0.group == g }) { person($0) } }
                        }
                    }
                }.padding(.top, 14).padding(.bottom, 24)
            }.scrollIndicators(.never)
        }
        .padding(.leading, 40).padding(.top, 68).frame(width: 1180, height: 760, alignment: .topLeading)
        .sheet(item: $editing) { AgentCard(agent: $0, id: $0.id, isNew: $0.name.isEmpty) }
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
        Button { editing = a } label: {
            VStack(spacing: 0) {
                Coin(agent: a, size: 94, gap: 5, ring: 4).padding(9)
                Text(a.name).type(17, .medium).padding(.top, 5)
                Text(a.role).type(14, .regular, Look.soft).multilineTextAlignment(.center)
                if a.resting { Text("Paused").type(14, .regular, Look.amber) } else if !a.makers.isEmpty { Text("Has a way in").type(14, .regular, Look.lilac) }
            }.frame(width: 168).padding(.vertical, 6)
        }.buttonStyle(Row(corner: 20))
        .dropDestination(for: Data.self) { d, _ in
            guard let i = d.first.flatMap(NSImage.init(data:)), let n = Photos.keep(i, gate) else { return false }
            gate.change(a.id) { $0.photo = n }; return true
        }
    }
}

/// One agent: its photo, its colour, and how it connects.
struct AgentCard: View {
    @Environment(Gate.self) private var gate; @Environment(Desk.self) private var desk; @Environment(\.dismiss) private var dismiss
    @State var agent: Agent          // what the card shows, saved with Done
    @State var id: Agent.ID
    let isNew: Bool
    @State private var said: String?
    private var now: Agent { gate.team.first { $0.id == id } ?? agent }
    private var taken: Bool { gate.taken(agent.trimmed.name, except: isNew ? nil : id) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 30) {
                Button(action: choose) { Coin(agent: agent, size: 116, gap: 5, ring: 4).padding(9) }.buttonStyle(.plain).focusEffectDisabled().pressable().accessibilityLabel("Choose a photo")
                    .dropDestination(for: Data.self) { d, _ in d.first.flatMap(NSImage.init(data:)).map { set($0) } ?? false }
                VStack(alignment: .leading, spacing: 10) {
                    field("Name", $agent.name); field("What it does", $agent.role); field("Group", $agent.group)
                    if taken { Text("There's already a \(agent.trimmed.name). Each agent needs its own name.").type(14, .regular, Look.amber) }
                    else { Text(agent.photo == nil ? "Drop a photo on the circle, or press it." : "Press the photo to change it.").type(14, .regular, Look.soft) }
                }
            }
            HStack(spacing: 10) {
                ForEach(Gate.colors, id: \.self) { c in
                    Button { agent.color = c } label: { Circle().fill(Color(hex: c)).frame(width: 22, height: 22).overlay { if agent.color == c { Circle().strokeBorder(Look.ink, lineWidth: 2).padding(-5) } }.padding(3) }.buttonStyle(.plain).pressable().accessibilityLabel("Colour \(c)")
                }
            }.padding(.top, 22)
            if !isNew {
                Text("Let it in").type(17, .medium).padding(.top, 26)
                HStack(spacing: 12) {
                    Text(now.makers.isEmpty ? "Pick the app it lives in. The first time it knocks, you say yes with Touch ID." : "Comes in through \(now.makers.map(\.words).joined(separator: " and ")).").type(14, .regular, Look.soft)
                    if !now.makers.isEmpty { Button("Take back") { gate.change(id) { $0.makers = [] } }.buttonStyle(Link()) }
                }.padding(.top, 2)
                HStack(spacing: 8) { ForEach(Connector.all) { c in Button(c.name) { connect(c) }.buttonStyle(Quiet(height: 40, wide: false)).disabled(!c.isHere).opacity(c.isHere ? 1 : 0.4) } }.padding(.top, 12)
                if let said { Text(said).type(14, .regular, Look.lilac).padding(.top, 10).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if !now.apps.isEmpty {
                    HStack { Text("May use \(now.apps.compactMap(appName).joined(separator: ", "))").type(14, .regular, Look.soft).lineLimit(2); Button("Take back") { gate.change(id) { $0.apps = [] } }.buttonStyle(Link()) }.padding(.top, 14)
                }
                Controls(agent: now).padding(.top, 20)
            }
            HStack(spacing: 10) { Button("Cancel") { dismiss() }.buttonStyle(Quiet()); Button(isNew ? "Add" : "Done") { done() }.buttonStyle(Main()).disabled(agent.trimmed.name.isEmpty || taken) }.padding(.top, 28)
        }.padding(32).frame(width: 600).background(Look.night).preferredColorScheme(.dark)
    }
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
    private func field(_ name: String, _ to: Binding<String>) -> some View {
        TextField(name, text: to).textFieldStyle(.plain).type(16).padding(.horizontal, 14).frame(height: 42).background(Look.button, in: .rect(cornerRadius: 12))
    }
    private func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]
        if p.runModal() == .OK, let u = p.url, let i = NSImage(contentsOf: u) { _ = set(i) }
    }
    private func set(_ i: NSImage) -> Bool { guard let n = Photos.keep(i, gate) else { return false }; agent.photo = n; return true }
    private func appName(_ id: String) -> String? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent }
    private func connect(_ c: Connector) {
        do { try c.connect(agent.name, keep: Keep(trash: gate.places(for: agent.name).trash, agent: "MacBridge")); said = "Done. Quit \(c.name) and open it again, then tell \(agent.name) to use MacBridge." }
        catch { said = (error as? Refusal)?.description ?? error.localizedDescription }
    }
}
extension Agent { var trimmed: Agent { var a = self; a.name = name.trimmingCharacters(in: .whitespaces); a.group = group.trimmingCharacters(in: .whitespaces).isEmpty ? "Agents" : group; return a } }

// MARK: Setup

struct SetupPage: View {
    @Environment(Gate.self) private var gate
    @State private var login = SMAppService.mainApp.status == .enabled
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(alignment: .leading, spacing: 0) {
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
                    }.frame(width: 520)
                    VStack(alignment: .leading, spacing: 8) {
                        folders("Agents work freely in", gate.settings.work, "Add a folder") { p in var s = gate.settings; s.work.append(p); gate.change(s) } remove: { i in var s = gate.settings; s.work.remove(at: i); gate.change(s) }
                        folders("Always ask before a change in", gate.settings.guarded.map(\.path), "Guard a folder") { p in var s = gate.settings; s.guarded.append(.init(path: p, label: "your \((p as NSString).lastPathComponent)")); gate.change(s) } remove: { i in var s = gate.settings; s.guarded.remove(at: i); gate.change(s) }.padding(.top, 22)
                        Text("Old versions go to \(gate.settings.trash)").type(14, .regular, Look.soft).padding(.top, 22)
                        VStack(alignment: .leading, spacing: 6) { phone }.padding(.top, 22)
                    }.frame(width: 520, alignment: .leading)
                }.padding(.top, 26)
            }.padding(.leading, 40).padding(.top, 68).frame(width: 1180, height: 760, alignment: .topLeading)
        }
    }
    @State private var adding = false
    /// The owner's phones, which can say yes when the owner is out.
    @ViewBuilder private var phone: some View {
        Text("Your phone").type(17, .medium, Look.soft)
        ForEach(gate.phones) { p in HStack { Text(p.name).type(15); Text("since \(p.made.formatted(.dateTime.day().month(.abbreviated)))").type(14, .regular, Look.soft); Spacer(); Button("Remove") { gate.remove(p) }.buttonStyle(Link(color: Look.soft)) } }
        if gate.settings.address == nil { Text("It can say yes for you when you're out, once you have an address.").type(14, .regular, Look.soft) }
        else if gate.reached, !gate.takesPhones { Text("Your address needs its update first: run scripts/address.sh again.").type(14, .regular, Look.amber) }
        else {
            if gate.phones.isEmpty { Text("It buzzes when an agent needs a yes and you're not here. You answer with Face ID.").type(14, .regular, Look.soft) }
            Button("Add a phone") { Task { await desk.loosen("let a phone ask to join") { gate.expectPhone(true); adding = true } } }.buttonStyle(Link()).disabled(!gate.reached).opacity(gate.reached ? 1 : 0.4)
                .sheet(isPresented: $adding) { AddPhone() }
        }
    }
    @State private var typed = ""
    /// For agents that don't live on this Mac: the address, who's connected, and letting somebody new in.
    @ViewBuilder private var internet: some View {
        Text("Agents from the internet").type(17, .medium, Look.soft).padding(.bottom, 4)
        if let address = gate.settings.address {
            let link = "https://\(address)/mcp"
            HStack {
                if let until = gate.expecting, until > .now {
                    VStack(alignment: .leading, spacing: 1) { Text(link).type(16, .medium).textSelection(.enabled); Text("Paste it in the app's connector settings. \(Int(until.timeIntervalSinceNow / 60) + 1) min left.").type(14, .regular, Look.amber) }
                    Spacer(); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }.buttonStyle(Quiet(height: 40, wide: false, fill: Look.lilac.opacity(0.14)))
                } else {
                    VStack(alignment: .leading, spacing: 1) { Text(address).type(16, .medium).lineLimit(1); Text(gate.reached ? "Online" : "Can't reach it right now").type(14, .regular, gate.reached ? Look.soft : Look.amber) }
                    Spacer(); Button("Connect an agent") { Task { await desk.loosen("let a new app ask to connect") { gate.expect(10) } } }.buttonStyle(Quiet(height: 40, wide: false, fill: Look.lilac.opacity(0.14))).disabled(!gate.reached).opacity(gate.reached ? 1 : 0.4)
                }
            }.padding(.horizontal, 20).frame(height: 76).background(Look.panel, in: .rect(cornerRadius: 18))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], alignment: .leading, spacing: 2) {
                ForEach(gate.links) { l in HStack { Text(l.app).type(15).lineLimit(1); Text("since \(l.made.formatted(.dateTime.day().month(.abbreviated)))").type(14, .regular, Look.soft); Spacer(); Button("Remove") { gate.remove(l) }.buttonStyle(Link(color: Look.soft)) } }
            }.padding(.horizontal, 20).padding(.top, 4)
        } else {
            HStack {
                TextField("Your address, such as macbridge.example.com", text: $typed).textFieldStyle(.plain).type(16)
                Button("Use it") { let a = typed.lowercased().replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ")); Task { await desk.loosen("let agents knock at \(a)") { var s = gate.settings; s.address = a; gate.change(s) } } }
                    .buttonStyle(Quiet(height: 40, wide: false, fill: Look.lilac.opacity(0.14))).disabled(!typed.contains(".")).opacity(typed.contains(".") ? 1 : 0.4)
            }.padding(.horizontal, 20).frame(height: 76).background(Look.panel, in: .rect(cornerRadius: 18))
            Text("Only for agents like ChatGPT, Claude and Grok on the web. The README says how to make an address.").type(14, .regular, Look.soft).fixedSize(horizontal: false, vertical: true).padding(.leading, 20).padding(.top, 2)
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
        HStack { VStack(alignment: .leading, spacing: 1) { Text(name).type(16, .medium); Text(why).type(14, .regular, Look.soft) }; Spacer(); Toggle(name, isOn: Binding { on } set: { turn($0) }).toggleStyle(Switch()).labelsHidden() }
            .padding(.leading, 20).padding(.trailing, 15).frame(height: 76).background(Look.panel, in: .rect(cornerRadius: 18))
    }
    @Environment(Desk.self) private var desk
    /// Taking a guard away, or adding a folder agents may change, opens the gate wider, so both need a finger.
    private func folders(_ title: String, _ list: [String], _ add: String, _ added: @escaping (String) -> Void, remove: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).type(17, .medium, Look.soft)
            ForEach(Array(list.enumerated()), id: \.offset) { i, p in
                HStack { Text(p.replacingOccurrences(of: "{agent}", with: "[their name]")).type(15).lineLimit(1).truncationMode(.middle); Spacer(); Button("Remove") { Task { await desk.loosen("change where agents may go") { remove(i) } } }.buttonStyle(Link(color: Look.soft)) }
            }
            Button(add) {
                let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false
                guard o.runModal() == .OK, let u = o.url else { return }
                Task { await desk.loosen("change where agents may go") { added((u.path as NSString).abbreviatingWithTildeInPath) } }
            }.buttonStyle(Link())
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
                Text("If it asks for a code: \(code)").type(14, .regular, Look.soft).monospacedDigit().textSelection(.enabled).padding(.top, 4)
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
