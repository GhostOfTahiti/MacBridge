import Bridge
import SwiftUI

struct Websites: View {
    @Environment(Desk.self) private var desk
    @State private var picked: UUID?
    @State private var typed = ""
    @State private var selected = ""
    @State private var message = ""
    @State private var rules: [String: SiteRule] = [:]
    @State private var waiting = false
    private var agents: [Agent] { desk.gate.team.filter { $0.stableID != nil && !$0.makers.isEmpty } }
    private var agent: Agent? { agents.first { $0.stableID == picked } ?? agents.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(agent.map { "\($0.name)’s websites" } ?? "Websites").type(26, .bold).lineLimit(1)
                Spacer()
                if let agent {
                    Menu {
                        ForEach(agents) { a in Button(a.name) { picked = a.stableID } }
                    } label: {
                        HStack { Text(agent.name).lineLimit(1); Image(systemName: "chevron.down") }
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).type(15, .medium, Look.lilac).frame(maxWidth: 190, alignment: .trailing)
                }
            }
            if let agent {
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Field(hint: "Web address", text: $typed, height: 40).onSubmit { add(agent) }
                            Button("Add") { add(agent) }.buttonStyle(Quiet.small)
                        }.disabled(waiting || desk.isDemo)
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(rules.keys.sorted(), id: \.self) { site in
                                    Button { selected = site; message = "" } label: {
                                        HStack {
                                            Text(site).type(15, .medium).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text(rules[site]?.rawValue.capitalized ?? "").small(Look.lilac)
                                        }.padding(.horizontal, 12).frame(height: 44)
                                    }.buttonStyle(Row(on: selected == site, corner: 12))
                                }
                            }
                        }
                    }.frame(width: 340)
                    VStack(alignment: .leading, spacing: 14) {
                        if let current = rules[selected] {
                            Text(selected).type(18, .bold).lineLimit(2).truncationMode(.middle).help(selected)
                            let sensitive = Sites.sensitive(selected)
                            ForEach(SiteRule.allCases, id: \.self) { rule in
                                if rule != .free || !sensitive {
                                    Button { change(rule, from: current, site: selected, agent: agent) } label: {
                                        HStack {
                                            Image(systemName: current == rule ? "checkmark.circle.fill" : "circle").foregroundStyle(Look.lilac)
                                            Text(rule.rawValue.capitalized)
                                            Spacer()
                                        }
                                    }.buttonStyle(Quiet(height: 42, fill: current == rule ? Look.lilac.opacity(0.14) : Look.button))
                                    .disabled(waiting || desk.isDemo)
                                }
                            }
                            Text(sensitive ? "This site needs your approval every time, unless you block it." :
                                    current == .free ? "This agent can use this site. Actions like sending or paying still ask." :
                                    current == .ask ? "You’ll be asked each time this agent uses this site." : "This agent can’t use this site.").small()
                        } else {
                            Text("Choose a website").type(20, .bold)
                            Text("Add a web address or choose a site on the left. Each agent has its own rules.").aside()
                        }
                        Spacer(minLength: 0)
                    }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Look.panel, in: .rect(cornerRadius: 18))
                }
                Text(message.isEmpty ? "New sites ask first. Each rule covers only the web address shown." : message)
                    .small(message.isEmpty ? Look.soft : Look.amber).lineLimit(2)
            } else {
                Text("Connect an agent to choose which websites it can use.").aside()
                Spacer()
            }
        }.padding(20).frame(width: 760, height: 455, alignment: .topLeading).background(Look.night)
        .onChange(of: agent?.stableID, initial: true) { typed = ""; selected = ""; refresh() }
        .onReceive(NotificationCenter.default.publisher(for: Sites.changed)) { _ in refresh() }
    }

    private func refresh() {
        message = ""
        guard let agent else { rules = [:]; return }
        do {
            rules = desk.isDemo ? ["https://docs.example.com": .free, "https://mail.example.com": .ask, "https://shop.example.com": .never] : try desk.gate.siteRules(for: agent)
            if rules[selected] == nil { selected = rules.keys.sorted().first ?? "" }
        } catch { rules = [:]; message = "Website rules couldn’t be read. Access is blocked." }
    }

    private func add(_ agent: Agent) {
        let raw = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let site = Sites.origin(raw.contains("://") ? raw : "https://" + raw) else { message = "Enter a web address such as https://example.com."; return }
        refresh()
        if rules[site] == nil { change(.ask, from: nil, site: site, agent: agent) }
        if rules[site] != nil { selected = site; typed = "" }
    }

    private func change(_ rule: SiteRule, from old: SiteRule?, site: String, agent: Agent) {
        guard !waiting, !desk.isDemo, old != rule else { return }
        func save() {
            do {
                guard self.agent?.stableID == agent.stableID, desk.gate.team.contains(agent),
                      try desk.gate.siteRules(for: agent)[site] == old else { refresh(); return }
                try desk.gate.setSiteRule(rule, origin: site, for: agent)
                refresh()
            } catch { message = "Couldn’t save this website rule." }
        }
        if rule == .free || old == .never {
            waiting = true
            Task {
                defer { waiting = false }
                let what = rule == .free ? "let \(agent.name) use \(site) without asking about the site" : "let \(agent.name) ask to use \(site)"
                await desk.loosen(what) { save() }
            }
        } else { save() }
    }
}
