import AppKit
import Bridge
import SwiftUI

struct FolderRules: View {
    @Environment(Desk.self) private var desk
    @State private var rows: [FileRule] = []
    @State private var picked: FileRule?
    @State private var agent: UUID?
    @State private var only = false
    @State private var waiting = false
    @State private var note = ""
    private var gate: Gate { desk.gate }
    private var agents: [Agent] { gate.team.filter { $0.stableID != nil && (desk.isDemo || !$0.makers.isEmpty) } }
    private var person: Agent? { agents.first { agent != nil && $0.stableID == agent } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Files and folders").type(26, .bold)
                Spacer()
                Button("Choose a file or folder", action: choose).buttonStyle(Quiet.small).disabled(desk.isDemo)
            }
            ScrollView(.horizontal) {
                Text(Places.words(picked?.path ?? "Choose an item to set a rule.")).aside().textSelection(.enabled).fixedSize()
            }.frame(height: 28)
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(rows.indices, id: \.self) { i in
                            let item = rows[i]
                            Button { select(item) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Places.words((item.path as NSString).lastPathComponent)).type(16, .medium).lineLimit(1).truncationMode(.middle)
                                    Text(label(item)).small(item.move == nil ? Look.soft : Look.amber).lineLimit(1)
                                }.padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                            }.buttonStyle(Row(on: picked == item)).help(item.path)
                        }
                        if rows.isEmpty { Text("No rules here yet.").aside().padding(.top, 18) }
                    }
                }.frame(width: 220)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !note.isEmpty { Text(note).small(Look.lilac) }
                        if let item = picked { editor(item) }
                        else {
                            Text("Choose what to protect").type(20, .medium)
                            Text("Reserve a folder for one agent, or ask before agents open or change a file.").aside()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }.background(Look.panel, in: .rect(cornerRadius: 18))
            }
        }
        .padding(20).frame(width: 760, height: 455).disabled(waiting)
        .onAppear { reload() }
        .onChange(of: gate.settings) { if !waiting { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !waiting && picked?.kind != .new { reload() }
        }
    }

    private func label(_ item: FileRule) -> String {
        if item.move != nil { return "Moved" }
        if !desk.isDemo && !item.available { return "Unavailable" }
        switch item.kind {
        case .new: return "New rule"
        case .guarded: return "Always ask"
        case .secret: return "Private"
        case .reserved:
            let name = gate.team.first { $0.stableID == item.assignment?.agent }?.name ?? "Removed agent"
            return item.assignment?.mode == .private ? "Only " + name : name + " can edit"
        case .work: return "Work folder"
        case .own: return "Developers"
        }
    }

    @ViewBuilder private func editor(_ item: FileRule) -> some View {
        let reserve = item.kind == .reserved || item.kind == .new && item.isFolder
        if let move = item.move {
            Text("This folder moved").type(20, .medium)
            Text("MacBridge recognised the same folder here.").aside()
            Text(Places.words(move)).type(15, .medium, Look.lilac).textSelection(.enabled)
            Text("The rule stays closed until you approve the new location.").aside()
            HStack {
                Button("Keep closed") { note = "Nothing changed." }.buttonStyle(Quiet.small)
                Button("Use new location") { save(item, .relocate) }.buttonStyle(Main(height: 40))
            }
        } else if !desk.isDemo && !item.available {
            Text("Can’t check this item").type(20, .medium)
            Text("Check its location in Finder before changing the rule.").aside()
        } else if reserve {
            Text("Who can see \((item.path as NSString).lastPathComponent)?").type(20, .medium)
            Menu {
                ForEach(agents) { a in
                    if let id = a.stableID { Button("\(a.name) · \(a.group)") { agent = id; note = "" } }
                }
            } label: {
                Text(person.map { "\($0.name) · \($0.group)" } ?? "Choose an agent").type(15, .medium, Look.lilac)
            }.menuStyle(.borderlessButton).fixedSize()
            if let person, let agent {
                choices("Everyone can read", "Only " + person.name)
                Text(only ? "Only \(person.name) can read and edit files here." : "\(person.name) can make changes. Other agents can read ordinary files here.").aside()
                Button("Save rule") { save(item, .reserve(agent, only ? .private : .write)) }.buttonStyle(Main(height: 40))
            } else {
                Text(agents.isEmpty ? "Connect an agent in Your team first." : "Choose who can change this folder.").aside()
            }
        } else {
            Text(item.isFolder ? "Protect this folder" : "Protect this file").type(20, .medium)
            choices("Always ask", "Private")
            Text(only ? "Ask before anyone reads or changes it." : "Ask before anyone changes it.").aside()
            Button("Save rule") { save(item, .protect(only)) }.buttonStyle(Main(height: 40))
        }
        if item.kind == .new {
            Button("Cancel") { reload() }.buttonStyle(Link())
        } else if item.kind != .work && item.kind != .own {
            HStack {
                Button("Revert") { select(item) }.buttonStyle(Link())
                Spacer()
                Button("Remove this rule") { save(item, .stop) }.buttonStyle(Link(color: Look.amber))
            }
        }
    }

    private func choices(_ first: String, _ second: String) -> some View {
        let selected = Quiet(height: 40, wide: false, fill: Look.moon, color: Look.onMoon)
        return HStack {
            Button(first) { only = false; note = "" }.buttonStyle(only ? Quiet.small : selected)
            Button(second) { only = true; note = "" }.buttonStyle(only ? selected : Quiet.small)
        }.lineLimit(1)
    }

    private func select(_ item: FileRule?) {
        picked = item; agent = item?.assignment?.agent
        only = item?.kind == .secret || item?.assignment?.mode == .private
        note = ""
    }
    private func reload() {
        rows = desk.isDemo ? FileRule.examples(gate.team.first?.stableID) : FileRule.list(gate.settings, home: gate.person)
        select(rows.first { $0.line == picked?.line && $0.kind == picked?.kind } ?? rows.first)
    }
    private func choose() {
        guard !desk.isDemo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.resolvesAliases = false
        panel.pick { urls in
            guard let url = urls.first else { return }
            do {
                let choice = try FileRule.pick(url.path, in: gate.settings, home: gate.person)
                reload()
                if let saved = rows.first(where: { $0.path == choice.path && ($0.kind == .reserved || !choice.isFolder) }) { select(saved) }
                else { rows.insert(choice, at: 0); select(choice) }
            } catch { note = String(describing: error) }
        }
    }

    private func save(_ item: FileRule, _ action: FileRule.Action) {
        guard !desk.isDemo, !waiting else { return }
        let before = gate.settings, team = gate.team
        do {
            let proposal = try item.applying(action, to: before, team: team, home: gate.person)
            guard proposal != before else { note = "That rule is already in place."; return }
            if case .protect(let secret) = action, item.kind == .new || secret && item.kind == .guarded {
                gate.change(proposal); reload(); return
            }
            waiting = true; note = "Waiting for Touch ID…"
            Task {
                defer { waiting = false }
                var result = "Nothing changed."
                let reason: String
                switch action {
                case .reserve(let id, let mode):
                    guard let person = team.first(where: { $0.stableID == id }) else { note = "Choose an agent again."; return }
                    reason = mode == .write ? "let only \(person.name) change" : "let only \(person.name) open or change"
                case .protect(let secret): reason = secret ? "ask before opening or changing" : "ask before changing"
                case .stop: reason = "remove this rule for"
                case .relocate: reason = "use the new location for"
                }
                await desk.loosen("\(reason) \(Places.words(item.path))") {
                    guard gate.settings == before, gate.team == team,
                          let checked = try? item.applying(action, to: gate.settings, team: gate.team, home: gate.person),
                          checked == proposal else { result = "Something changed. Choose the item again."; return }
                    gate.change(checked); result = "Rule updated."
                }
                reload(); note = result
            }
        } catch { note = String(describing: error) }
    }
}
