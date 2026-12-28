import AppKit
import Bridge
import SwiftUI

struct Permissions: View {
    @State var websites = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([false, true], id: \.self) { site in
                    let on = websites == site
                    Button(site ? "Websites" : "Files and folders") { websites = site }
                        .buttonStyle(Quiet(height: 38, wide: false, fill: on ? Look.moon : Look.button, color: on ? Look.onMoon : Look.ink))
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.top, 14)
            if websites { Websites() } else { FolderRules() }
        }.background(Look.night)
    }
}

/// The approval window keeps the keyboard and the sensor. This panel can only show details.
final class RequestDetails: NSPanel {
    override var canBecomeKey: Bool { false }
    let ask: Ask
    init(_ ask: Ask, desk: Desk, beside anchor: NSWindow?, popup: Bool) {
        self.ask = ask
        super.init(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                   styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Request details"
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(Look.night)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = popup ? .statusBar : .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: RequestContents(ask: ask).environment(desk.gate).environment(desk))
        host.sizingOptions = []
        contentView = host
        center()
        guard let anchor, let screen = anchor.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let box = anchor.frame
        if popup {
            // Leave the card exactly where it was. The reader scrolls on a short display.
            let room = box.minY - screen.minY - 24
            let height = min(frame.height, max(100, room))
            setFrame(NSRect(x: screen.midX - 360, y: screen.minY + 12 + max(0, room - height),
                            width: 720, height: height), display: false)
        } else {
            setFrameOrigin(NSPoint(x: min(screen.maxX - frame.width, box.maxX - frame.width),
                                   y: max(screen.minY, box.midY - frame.height / 2)))
        }
    }
}

struct RequestContents: View {
    let ask: Ask
    var body: some View {
        GeometryReader { area in
            ScrollView {
                if ask.fileReview != nil {
                    FileReview(ask: ask).frame(width: area.size.width, height: max(390, area.size.height))
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(ask.agent) wants to \(ask.title)").type(26, .bold)
                        Text(verbatim: ask.full).type(15).textSelection(.enabled)
                        if !ask.why.isEmpty { Text("\(ask.agent) says “\(ask.why)”").aside() }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
            }
        }.background(Look.night)
    }
}
