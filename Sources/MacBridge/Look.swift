import AppKit
import Bridge
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Colours, type and small parts, all in one place.
enum Look {
    static let night = Color(hex: "#050407"), panel = Color(hex: "#110E19"), raised = Color(hex: "#15111F"), button = Color(hex: "#1B1629")
    static let ink = Color(hex: "#F1EDFB"), soft = Color(hex: "#B3ACC6"), quiet = Color(hex: "#948DAA")
    static let moon = Color(hex: "#E4D9FF"), onMoon = Color(hex: "#1A0B38"), lilac = Color(hex: "#CDBBFF"), amber = Color(hex: "#F0AE55")
    static let moonlight = LinearGradient(colors: [Color(hex: "#F0E9FF"), Color(hex: "#C6AFFB")], startPoint: .top, endPoint: .bottom)
    static let settle = Animation.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.35)

    static func file(_ name: String) -> URL { (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent(name) }
    static func image(_ name: String) -> NSImage { NSImage(contentsOf: file(name)) ?? NSImage() }
    @MainActor static let torii = image("torii.png"), bar = image("bar.png"), logo = image("logo.png")
    /// The gate alone in the logo's own purple, without the empty edge around it. For the menu bar.
    @MainActor static let smallGate: NSImage = {
        let art = torii, i = art.size, k = i.width / 1314, cut = NSRect(x: 43 * k, y: i.height - 1078 * k, width: 1228 * k, height: 1043 * k)
        return NSImage(size: NSSize(width: 150, height: 127), flipped: false) { r in
            art.draw(in: r, from: cut, operation: .sourceOver, fraction: 1); NSColor(rgb: 0x4B1FB0).set(); r.fill(using: .sourceAtop); return true
        }
    }()

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(weight == .bold ? "ZenKakuGothicNew-Bold" : weight == .medium ? "ZenKakuGothicNew-Medium" : "ZenKakuGothicNew-Regular", fixedSize: size + (size > 30 ? 2 : 1))
    }
    static func loadFonts() {
        for w in ["Regular", "Medium", "Bold"] { CTFontManagerRegisterFontsForURL(file("Fonts/ZenKakuGothicNew-\(w).ttf") as CFURL, .process, nil) }
    }
}

extension Color {
    init(hex: String) { let c = Color.parts(hex); self.init(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }
    static func parts(_ hex: String) -> SIMD3<Float> {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xA366FF
        return SIMD3(Float(v >> 16 & 255), Float(v >> 8 & 255), Float(v & 255)) / 255
    }
}
extension NSColor {
    convenience init(rgb v: Int) { self.init(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
}
extension View {
    /// Sizes are the ones from 1.0.0. On the screen everything is a little bigger since 1.1.0.
    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, _ color: Color = Look.ink) -> some View { font(Look.font(size, weight)).foregroundStyle(color) }
    /// The two sizes for what goes with something.
    func small(_ color: Color = Look.soft) -> some View { type(14, .regular, color) }
    func aside(_ color: Color = Look.soft) -> some View { type(15, .regular, color) }
    /// A dark plate for one thing with its button.
    func plate() -> some View { padding(.horizontal, 20).frame(height: 76).background(Look.panel, in: .rect(cornerRadius: 18)) }
    /// The pointing hand, for anything that can be pressed.
    func pressable() -> some View { pointerStyle(.link) }
}

/// Agent photos, read once from MacBridge's Photos folder.
@MainActor enum Photos {
    private static var seen: [String: NSImage] = [:]
    static func image(_ name: String?, _ gate: Gate) -> NSImage? {
        guard let name else { return nil }
        if let i = seen[name] { return i }
        let i = NSImage(contentsOfFile: gate.folder + "/Photos/" + name); seen[name] = i
        return i
    }
    /// Gives each picture to the agent it's named after, and says how that went.
    static func add(_ files: [URL], _ gate: Gate) -> String {
        var done = Set<String>(), nobody: [String] = []
        for f in files where UTType(filenameExtension: f.pathExtension)?.conforms(to: .image) == true {
            guard let a = gate.owner(of: f.lastPathComponent) else { nobody.append(f.lastPathComponent); continue }
            if done.contains(a.id) { continue }      // the same picture again in another format
            if let i = NSImage(contentsOf: f), let n = keep(i, gate) { gate.change(a.id) { $0.photo = n }; done.insert(a.id) }
        }
        let rest = nobody.isEmpty ? "" : " Nobody here matches \(nobody.prefix(3).joined(separator: ", "))\(nobody.count > 3 ? " and \(nobody.count - 3) more" : "")."
        return (done.isEmpty ? "No photos added." : done.count == 1 ? "One photo added." : "\(done.count) photos added.") + rest
    }
    /// Crops to a square around the face, or around the middle when there's no face. Saves it and returns its name.
    static func keep(_ image: NSImage, _ gate: Gate) -> String? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = Double(cg.width), h = Double(cg.height), look = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([look])
        var side = min(w, h), x = w / 2, y = h / 2
        if let f = look.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox {
            side = min(side, max(f.width * w, f.height * h) * 1.85); x = f.midX * w; y = (1 - f.midY - f.height * 0.08) * h      // a little up, for the hair
        }
        guard let square = cg.cropping(to: CGRect(x: min(max(x - side / 2, 0), w - side), y: min(max(y - side / 2, 0), h - side), width: side, height: side).integral),
              let c = CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(square, in: CGRect(x: 0, y: 0, width: 640, height: 640))
        guard let out = c.makeImage(), let d = NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        let name = UUID().uuidString + ".jpg"
        return (try? d.write(to: URL(fileURLWithPath: gate.folder + "/Photos/" + name))) == nil ? nil : name
    }
}

/// An agent's round photo with its own colour around it. The first letter stands in until there's a photo.
struct Coin: View {
    @Environment(Gate.self) private var gate
    let agent: Agent, size: CGFloat
    var gap: CGFloat = 3, ring: CGFloat = 2.5
    var body: some View {
        ZStack {
            Circle().fill(Look.button)
            if let i = Photos.image(agent.photo, gate) { Image(nsImage: i).resizable().interpolation(.high).scaledToFill().clipShape(Circle()) }
            else { Text(agent.name.prefix(1).uppercased()).type(size * 0.42, .medium, Color(hex: agent.color)) }
        }
        .frame(width: size, height: size)
        .fixedSize()
        .overlay { Circle().strokeBorder(Color(hex: agent.color), lineWidth: ring).padding(-gap - ring) }
        .accessibilityHidden(true)
    }
}

/// Main: the one bright button. Quiet: everything else.
struct Main: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration c: Configuration) -> some View { MainBody(height: height, pressed: c.isPressed, label: c.label) }
}
private struct MainBody<Label: View>: View {
    let height: CGFloat, pressed: Bool, label: Label
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        label.type(height > 48 ? 16 : 15, .bold, Look.onMoon).padding(.horizontal, 20).frame(height: height).frame(minWidth: 0, maxWidth: .infinity)
            .background(Look.moon.opacity(pressed ? 0.82 : 1), in: .rect(cornerRadius: height * 0.27)).contentShape(.rect).pressable()
            .opacity(enabled ? 1 : 0.4)
    }
}
struct Quiet: ButtonStyle {
    var height: CGFloat = 44, wide = true, fill: Color = Look.button, color: Color = Look.ink
    static let small = Quiet(height: 40, wide: false), lit = Quiet(height: 40, wide: false, fill: Look.lilac.opacity(0.14))
    func makeBody(configuration c: Configuration) -> some View {
        Hover { over in
            c.label.type(15, .medium, color).padding(.horizontal, wide ? 20 : 14).frame(height: height).frame(maxWidth: wide ? .infinity : nil)
                .background(fill, in: .rect(cornerRadius: min(12, height * 0.28)))
                .overlay { RoundedRectangle(cornerRadius: min(12, height * 0.28)).fill(.white.opacity(c.isPressed ? 0.10 : over ? 0.05 : 0)) }.contentShape(.rect)
        }
    }
}
/// A list row that lights up under the pointer.
struct Row: ButtonStyle {
    var on = false, corner: CGFloat = 16
    func makeBody(configuration c: Configuration) -> some View { Hover { over in c.label.contentShape(.rect).background(on ? Look.raised : over ? Look.raised.opacity(0.7) : .clear, in: .rect(cornerRadius: corner)) } }
}
/// Knows whether the pointer is over it.
struct Hover<V: View>: View {
    @ViewBuilder let show: (Bool) -> V; @State private var over = false
    var body: some View { show(over).onHover { over = $0 }.pressable() }
}
struct Link: ButtonStyle {
    var color = Look.lilac
    func makeBody(configuration c: Configuration) -> some View { c.label.small(color).frame(minHeight: 28).opacity(c.isPressed ? 0.7 : 1).contentShape(.rect).pressable() }
}

/// A small night sky with the moon as its knob.
struct Switch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            Capsule().fill(c.isOn ? Color(hex: "#6A35D6") : Look.button).overlay { Capsule().strokeBorder(.white.opacity(c.isOn ? 0 : 0.14)) }.frame(width: 54, height: 32)
                .overlay(alignment: c.isOn ? .trailing : .leading) {
                    Circle().fill(c.isOn ? AnyShapeStyle(Look.moonlight) : AnyShapeStyle(Look.quiet)).frame(width: 24, height: 24).padding(4)
                }.frame(width: 64, height: 44).contentShape(.rect)
        }.buttonStyle(.plain).pressable().animation(.snappy(duration: 0.2), value: c.isOn).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// "38 min", "2 h", "now".
func ago(_ d: Date) -> String {
    let m = Int(-d.timeIntervalSinceNow / 60)
    return m < 1 ? "now" : m < 60 ? "\(m) min" : m < 1440 ? "\(m / 60) h" : "\(m / 1440) d"
}
extension Date { var short: String { formatted(.dateTime.day().month(.abbreviated)) } }
extension Gate {
    /// The card of an agent, or a plain one for somebody who isn't on the team.
    func face(_ name: String) -> Agent { agent(name) ?? Agent(name: name, role: "", group: "", color: "#F0AE55") }
}
func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
extension NSOpenPanel {
    /// macOS's window for picking a file, held by the window it was asked from. On its own it could open out of sight, and then MacBridge waited for it and took no click any more.
    func pick(_ then: @escaping @MainActor ([URL]) -> Void) {
        let done = { @MainActor [self] (r: NSApplication.ModalResponse) in orderOut(nil); if r == .OK { let u = urls; DispatchQueue.main.async { then(u) } } }
        guard var w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return begin(completionHandler: done) }
        while let s = w.attachedSheet { w = s }
        beginSheetModal(for: w, completionHandler: done)
    }
}
