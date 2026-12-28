import AppKit
import SwiftUI

/// Draw outside Chrome so the page never receives the agent's name or reason.
struct ChromeMark: View {
    let note: String, color: Color
    var body: some View {
        Text(verbatim: note).type(14, .medium).lineLimit(2).padding(.horizontal, 14).padding(.vertical, 9)
            .background(Look.panel, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(color, lineWidth: 2) }
    }

    @MainActor static func show(_ rect: CGRect, _ note: String, _ hex: String) {
        guard !rect.isEmpty, let top = NSScreen.screens.first?.frame.maxY else { return }
        let color = Color(hex: hex)
        let box = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        let view = ChromeMark(note: note, color: color)
        let height: CGFloat = 64, width = max(320, box.width)
        let above = box.minY < height
        let frame = CGRect(x: box.midX - width / 2, y: box.minY - (above ? 0 : height), width: width, height: box.height + height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.ignoresMouseEvents = true
        panel.level = .floating; panel.hidesOnDeactivate = false; panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: ZStack {
            RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 2).frame(width: box.width, height: box.height)
                .offset(y: above ? height / 2 : -height / 2)
            view.frame(maxWidth: 430).offset(y: above ? -box.height / 2 : box.height / 2)
        })
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { panel.orderOut(nil) }
    }
}
