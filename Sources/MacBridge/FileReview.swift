import Bridge
import SwiftUI

/// Read-only companion to the existing approval card.
struct FileReview: View {
    @Environment(Desk.self) private var desk
    let ask: Ask
    @State private var selected = 0

    static func sample(hour: Bool) -> Ask { Ask.sampleFileReview(hour: hour) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch ask.fileReview {
            case let .files(folder, files):
                heading("\(ask.agent) wants to create \(files.count) \(files.count == 1 ? "file" : "files")", folder)
                documents(files)
            case let .hour(folder, maker):
                heading("Let \(ask.agent) work here for an hour?", folder)
                hour(maker)
            case nil: EmptyView()
            }
            if !ask.why.isEmpty {
                ScrollView {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(ask.agent) says").type(14, .bold)
                        Text(verbatim: "“\(ask.why)”").small().textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 48)
            }
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.night)
    }

    private func heading(_ title: String, _ folder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal) { Text(verbatim: title).type(29, .bold) }
            ScrollView(.horizontal) { Text(verbatim: folder).aside().textSelection(.enabled) }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func documents(_ files: [Ask.FileReview.File]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(files.indices, id: \.self) { i in
                        Button { selected = i } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "doc.text").foregroundStyle(i == selected ? Look.onMoon : Look.lilac)
                                Text(verbatim: files[i].name).type(14, .medium, i == selected ? Look.onMoon : Look.ink).multilineTextAlignment(.leading)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(i == selected ? Look.moon : Look.button, in: .rect(cornerRadius: 12))
                        }.buttonStyle(.plain).pressable().accessibilityAddTraits(i == selected ? .isSelected : [])
                    }
                }
            }.frame(width: 202)
            if let i = files.indices.contains(selected) ? selected : files.indices.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: files[i].name).type(19, .bold)
                        Text("New file · \(i + 1) of \(files.count)").small(Look.lilac)
                        Text(verbatim: files[i].contents).type(15).lineSpacing(3).padding(.top, 10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
                }.id(i).background(Look.panel, in: .rect(cornerRadius: 18))
            }
        }
    }

    private func hour(_ maker: String) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 14) {
                    if let agent = desk.gate.agent(ask.agent) {
                        Coin(agent: agent, size: 64).environment(desk.gate)
                    } else {
                        Text(ask.agent.prefix(1)).type(26, .medium, Look.lilac).frame(width: 64, height: 64).background(Look.button, in: Circle())
                    }
                    Text(verbatim: "\(ask.agent) · \(maker)").small().multilineTextAlignment(.center)
                }.frame(width: 156).padding(.top, 10)
                VStack(alignment: .leading, spacing: 5) {
                    Text("What \(ask.agent) could do").type(19, .bold)
                    Text("Add or edit ordinary files here without asking again.").aside()
                    Text("What the hour doesn’t cover").type(16, .bold).padding(.top, 8)
                    Text("Private or protected files, links, other folders, moving or deleting files and running commands.").aside()
                    Text("Ends one hour after you agree").type(16, .bold).padding(.top, 8)
                    Text("Pausing \(ask.agent) or shutting the gate ends it sooner.").aside()
                }
            }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Look.panel, in: .rect(cornerRadius: 18))
    }
}
