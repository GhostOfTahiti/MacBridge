import AppKit
import ApplicationServices
import Bridge
@preconcurrency import ScreenCaptureKit

/// Sees and uses other apps through macOS's own accessibility system, mostly without bringing them to the front.
actor MacHands: Hands {
    private struct Thing { let element: AXUIElement, role: String, label: String, frame: CGRect, secret: Bool }
    private var things: [String: [String: Thing]] = [:]     // app id → e1, e2 … from the last look

    private static let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications", "/System/Library/CoreServices"]
    /// Where an app lives. One in an Applications folder goes first: an agent could make another that says it's the same.
    private static func place(_ id: String) -> (url: URL, installed: Bool)? {
        let all = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id); if let u = all.first(where: { u in folders.contains { u.path.hasPrefix($0 + "/") } }) { return (u, true) }
        return all.first.map { ($0, false) }
    }
    /// By its name, by its id, or by a part of its name when only one app fits: "Word" is Microsoft Word.
    func find(_ app: String) async -> (name: String, id: String)? {
        await MainActor.run {
            let want = app.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces), w = NSWorkspace.shared; guard !want.isEmpty, !want.contains("/") else { return nil }
            func one(_ u: URL) -> (name: String, id: String)? { Bundle(url: u)?.bundleIdentifier.map { (u.deletingPathExtension().lastPathComponent, $0) } }
            if let r = w.runningApplications.first(where: { $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == want || $0.bundleIdentifier?.lowercased() == want) }), let id = r.bundleIdentifier { return (r.localizedName ?? app, id) }
            let all = Self.folders.dropLast().flatMap { f in ((try? FileManager.default.contentsOfDirectory(atPath: f)) ?? []).filter { $0.hasSuffix(".app") }.map { URL(fileURLWithPath: f + "/" + $0) } }
            if let u = all.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == want }) ?? (want.contains(".") ? w.urlForApplication(withBundleIdentifier: app) : nil) { return one(u) }
            let near = all.filter { $0.deletingPathExtension().lastPathComponent.lowercased().split(separator: " ").joined(separator: " ").contains(want) }; return want.count > 2 && near.count == 1 ? one(near[0]) : nil
        }
    }
    /// The app's real windows. True for one that's on the screen, false for one on another desktop, such as when the owner's app fills the screen.
    private static func windows(_ pid: pid_t) -> [Bool] {
        (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == pid, w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0 > 80 else { return nil }
            return w[kCGWindowIsOnscreen as String] as? Bool == true
        }
    }
    /// Whose window lies on top of the others.
    private static func top() -> pid_t? {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).first { $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowAlpha as String] as? Double ?? 1 > 0.01 }?[kCGWindowOwnerPID as String] as? pid_t
    }
    /// Starts it, and is back as soon as its window is there.
    private func start(_ u: URL) async throws -> (pid: pid_t, window: Bool) {
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        let pid = try await NSWorkspace.shared.openApplication(at: u, configuration: c).processIdentifier
        var elsewhere = 0
        for _ in 0..<50 { let w = Self.windows(pid); elsewhere = w.isEmpty ? 0 : elsewhere + 1; if w.contains(true) || elsewhere > 8 { return (pid, true) }; try await Task.sleep(for: .milliseconds(50)) }
        return (pid, false)
    }
    func open(_ id: String) async throws -> String {
        guard let app = Self.place(id), app.installed else { throw Refusal("It isn't in an Applications folder, so agents can't open it.") }
        await Focus.shared.hold(id, 12)
        let r = try await start(app.url)
        if !r.window { return "It's starting, behind the other windows." }
        return Self.top() == r.pid ? "It's open." : "It's open, behind the other windows."
    }
    func label(_ id: String, _ element: String) async -> String? { things[id]?[element]?.label }

    /// The running app. If it isn't there yet it opens behind the owner's windows: in sight, never in the way.
    private func process(_ id: String) async throws -> pid_t {
        func running() -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier }
        if let p = running() { await Focus.shared.hold(id, 2); return p }
        await Focus.shared.hold(id, 12)                                  // some apps come forward long after they were opened
        guard let app = Self.place(id) else { throw Refusal("That app isn't installed.") }
        let p = try await start(app.url).pid; try await Task.sleep(for: .milliseconds(200)); return p      // its window opens behind what the owner is doing
    }

    // MARK: Looking

    private func get(_ e: AXUIElement, _ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil }
    private func element(_ v: CFTypeRef?) -> AXUIElement? { v.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil } }
    private func window(_ app: AXUIElement) -> AXUIElement? {
        for a in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] { if let w = element(get(app, a)) { return w } }
        return (get(app, kAXWindowsAttribute) as? [AXUIElement])?.first
    }

    private static let fields = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute]
    private static let useful: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider", "AXStaticText", "AXHeading", "AXImage", "AXTab", "AXCell", "AXRow", "AXDisclosureTriangle", "AXIncrementor", "AXSwitch", "AXMenuItem"]

    private func list(_ id: String, _ pid: pid_t) throws -> (title: String, lines: [String], frame: CGRect) {
        things[id] = nil
        guard AXIsProcessTrusted() else { throw Refusal("MacBridge can't see into apps yet. The owner turns it on in MacBridge, Setup, \"Press buttons in apps\".") }
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 3)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)     // Electron apps stay silent without this
        guard let top = window(app) else { return ("no open window", [], .zero) }
        var windowFrame = CGRect.zero
        var found: [String: Thing] = [:], lines: [String] = [], n = 0
        func go(_ e: AXUIElement, _ depth: Int) {
            guard depth < 45, n < 350 else { return }
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, Self.fields as CFArray, [], &raw) == .success, let v = raw as? [CFTypeRef], v.count == Self.fields.count else { return }
            func text(_ i: Int) -> String { (v[i] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let role = text(0), secret = text(1) == "AXSecureTextField"
            var p = CGPoint.zero, s = CGSize.zero
            if CFGetTypeID(v[5]) == AXValueGetTypeID() { AXValueGetValue(v[5] as! AXValue, .cgPoint, &p) }
            if CFGetTypeID(v[6]) == AXValueGetTypeID() { AXValueGetValue(v[6] as! AXValue, .cgSize, &s) }
            if depth == 0 { windowFrame = CGRect(origin: p, size: s) }
            let name = [text(2), text(3), text(9), text(10)].first { !$0.isEmpty } ?? "", value = secret ? "(hidden)" : v[4] is String ? text(4) : (v[4] as? NSNumber).map { "\($0)" } ?? ""
            if Self.useful.contains(role), !(name.isEmpty && value.isEmpty && ["AXStaticText", "AXImage", "AXCell", "AXRow"].contains(role)) {
                n += 1; let k = "e\(n)"
                found[k] = Thing(element: e, role: role, label: name.isEmpty ? value : name, frame: CGRect(origin: p, size: s), secret: secret)
                let off = (v[7] as? Bool) == false ? " (off)" : ""
                lines.append("\(k) \(role.dropFirst(2)) \(name.prefix(120))\(value.isEmpty || value == name ? "" : " = \(value.prefix(300))")\(off)")
            }
            for c in v[8] as? [AXUIElement] ?? [] { go(c, depth + 1) }
        }
        go(top, 0); things[id] = found
        return ((get(top, kAXTitleAttribute) as? String) ?? "", lines, windowFrame)
    }

    func look(_ id: String, picture: Bool) async throws -> [Content] {
        let pid = try await process(id), l = try list(id, pid)
        var out: [Content] = [.text("Window: \(l.title)\n" + l.lines.joined(separator: "\n"))]
        if picture { do { out.append(try await shot(pid, WindowMatch(l.title, l.frame))) } catch { out.append(.text((error as? Refusal)?.description ?? "No picture: \(error.localizedDescription)")) } }
        return out
    }
    private func shot(_ pid: pid_t, _ target: WindowMatch) async throws -> Content {
        guard CGPreflightScreenCaptureAccess() else { throw Refusal("No picture: the owner hasn't turned on \"See your apps\" in MacBridge, Setup.") }
        let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let windows = all.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 }
        guard let index = target.index(in: windows.map { WindowMatch($0.title ?? "", $0.frame) }) else {
            throw Refusal("No picture: couldn't match the window to its controls. Look again.")
        }
        let w = windows[index]
        let c = SCStreamConfiguration(), scale = min(1.5, 1600 / max(w.frame.width, w.frame.height))
        c.width = Int(w.frame.width * scale); c.height = Int(w.frame.height * scale); c.showsCursor = false
        let i = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)
        guard let d = NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { throw Refusal("No picture.") }
        return .image(d, "image/jpeg")
    }

    // MARK: Using

    func use(_ id: String, steps: [JSON], still: @Sendable () async throws -> Void) async throws -> [Content] {
        let pid = try await process(id)
        if things[id] == nil { _ = try list(id, pid) }
        for (i, s) in steps.enumerated() {
            try await still()
            await Focus.shared.hold(id, 2)
            do {
                if let p = s["press"].string { try await press(try thing(id, p), pid) }
                else if let t = s["type"].string { try await type(t, into: try s["into"].string.map { try thing(id, $0) }, pid) }
                else if let k = s["key"].string { try await key(k, pid) }
                else if let m = s["menu"].string { try menu(m, pid) }
                else if let w = s["scroll"].string { try scroll(try thing(id, w), s["by"].int ?? 5, pid) }
                else if let w = s["wait"].int { try await Task.sleep(for: .seconds(min(max(w, 0), 20))) }
                else { throw Refusal("unknown step") }
            } catch { throw Refusal("Step \(i + 1) didn't work: \((error as? Refusal)?.description ?? error.localizedDescription) The steps before it were done. Look again.") }
            try await Task.sleep(for: .milliseconds(180))
        }
        let l = try list(id, pid)
        return [.text("Done. Now:\nWindow: \(l.title)\n" + l.lines.prefix(150).joined(separator: "\n"))]
    }
    private func thing(_ id: String, _ want: String) throws -> Thing {
        let all = things[id] ?? [:]
        if let t = all[want] { return t }
        let same = all.values.filter { $0.label.caseInsensitiveCompare(want) == .orderedSame && $0.role != "AXStaticText" }
        guard same.count == 1 else { throw Refusal(same.isEmpty ? "there's nothing called \"\(want)\"." : "\(same.count) things are called \"\(want)\", so use its number.") }
        return same[0]
    }
    private func press(_ t: Thing, _ pid: pid_t) async throws {
        if AXUIElementPerformAction(t.element, kAXPressAction as CFString) == .success { return }
        // Some controls only understand a real click. It's sent to this app alone, never to whatever is in front.
        guard t.frame.width > 0 else { throw Refusal("it can't be pressed.") }
        try await keyboard(pid)
        let at = CGPoint(x: t.frame.midX, y: t.frame.midY)
        for k in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: k, mouseCursorPosition: at, mouseButton: .left)?.postToPid(pid); try await Task.sleep(for: .milliseconds(40)) }
    }
    private func type(_ text: String, into t: Thing?, _ pid: pid_t) async throws {
        if let t {
            guard !t.secret else { throw Refusal("agents never type passwords.") }
            if NSRunningApplication(processIdentifier: pid)?.isActive == true { AXUIElementSetAttributeValue(t.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
            if AXUIElementSetAttributeValue(t.element, kAXSelectedTextAttribute as CFString, text as CFString) == .success, (get(t.element, kAXValueAttribute) as? String)?.contains(text) == true { return }
            if AXUIElementSetAttributeValue(t.element, kAXValueAttribute as CFString, text as CFString) == .success { return }
        }
        let units = Array(text.utf16)
        for at in stride(from: 0, to: units.count, by: 18) {
            try await keyboard(pid)
            if let t, get(t.element, kAXFocusedAttribute) as? Bool != true { throw Refusal("Select the field and try again.") }
            let part = Array(units[at..<min(at + 18, units.count)])
            for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down); e?.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part); e?.postToPid(pid) }
            try await Task.sleep(for: .milliseconds(12))
        }
    }
    private static let codes: [String: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121]
    private func keyboard(_ pid: pid_t) async throws {
        guard NSRunningApplication(processIdentifier: pid)?.isActive == true else { throw await Focus.needed(pid) }
        if let e = element(get(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute)),
           get(e, kAXSubroleAttribute) as? String == "AXSecureTextField" { throw Refusal("This step needs the owner.") }
    }
    private func key(_ k: String, _ pid: pid_t) async throws {
        try await keyboard(pid)
        let parts = k.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.last, let code = Self.codes[last] else { throw Refusal("there's no key called \"\(k)\".") }
        var f = CGEventFlags()
        for m in parts.dropLast() { switch m { case "cmd", "command": f.insert(.maskCommand); case "shift": f.insert(.maskShift); case "opt", "option", "alt": f.insert(.maskAlternate); case "ctrl", "control": f.insert(.maskControl); default: throw Refusal("there's no key called \"\(m)\".") } }
        for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down); e?.flags = f; e?.postToPid(pid) }
    }
    private func menu(_ path: String, _ pid: pid_t) throws {
        guard var at = element(get(AXUIElementCreateApplication(pid), kAXMenuBarAttribute)) else { throw Refusal("it has no menus.") }
        for name in path.split(separator: ">").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            var kids = get(at, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if kids.count == 1, (get(kids[0], kAXRoleAttribute) as? String) == "AXMenu" { kids = get(kids[0], kAXChildrenAttribute) as? [AXUIElement] ?? [] }
            guard let next = kids.first(where: { (get($0, kAXTitleAttribute) as? String)?.replacingOccurrences(of: "…", with: "").caseInsensitiveCompare(name.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")) == .orderedSame }) else { throw Refusal("there's no menu called \"\(name)\".") }
            at = next
        }
        guard AXUIElementPerformAction(at, kAXPressAction as CFString) == .success else { throw Refusal("that menu is greyed out.") }
    }
    private func scroll(_ t: Thing, _ by: Int, _ pid: pid_t) throws {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(-by), wheel2: 0, wheel3: 0)
        e?.location = CGPoint(x: t.frame.midX, y: t.frame.midY); e?.postToPid(pid)
    }

    // MARK: Chrome

    private struct Target {
        let tab, url: String
        let page, element: AXUIElement
        let control: WebPage.Control
    }
    private var targets: [String: Target] = [:]

    func chrome(_ action: String, _ a: JSON, still: @MainActor @Sendable () throws -> Void) async throws -> [Content] {
        let navigating = action == "next" || action == "previous"
        let page = navigating || ["inspect", "read", "press", "type"].contains(action)
        if page && !AXIsProcessTrusted() { throw Refusal("Turn on “Press buttons in apps” in MacBridge Setup to use Chrome pages.") }
        let pid = try await process("com.google.Chrome")
        if navigating || action == "press" { try await keyboard(pid) }
        let inspect = action == "inspect" || action == "read"
        let tab = a["tab"].string ?? "", url = a["url"].string ?? ""
        func metadata(_ step: String) async throws -> JSON {
            try await still()
            // Chrome's ordinary tab commands only. Neither typed text nor page scripts go to osascript.
            let args: JSON = ["action": .string(step), "tab": .string(tab), "url": .string(url)]
            let raw = try await script(Self.chromeScript, String(decoding: args.line, as: UTF8.self))
            guard let r = JSON.parse(Data(raw.utf8)) else { throw Refusal("Chrome gave no answer.") }
            if r["focus"].bool == true { throw await Focus.needed(pid) }
            if let e = r["error"].string { throw Refusal(e) }
            return r
        }
        let info = try await metadata(page ? (inspect ? "select" : "verify") : action)
        if !page {
            if let say = info["say"].string { return [.text(say)] }
            return [.text(String(decoding: info.line, as: UTF8.self))]
        }
        let changed = Refusal("Chrome’s tab or field changed. Read the page again.")
        guard let x = info["x"].number, let y = info["y"].number, let width = info["width"].number,
              let height = info["height"].number, let title = info["title"].string else { throw changed }
        let box = CGRect(x: x, y: y, width: width, height: height)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        var windows = get(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        // On another desktop Chrome can expose its main window but omit it from AXWindows.
        if let main = element(get(app, kAXMainWindowAttribute)), !windows.contains(where: { CFEqual($0, main) }) {
            windows.append(main)
        }
        let candidates = windows.map { WindowMatch(get($0, kAXTitleAttribute) as? String ?? "", frame($0)) }
        guard let index = WindowMatch(title, box).chromeIndex(in: candidates) else {
            if NSRunningApplication(processIdentifier: pid)?.isActive != true { throw await Focus.needed(pid) }
            throw changed
        }
        let window = windows[index]
        func available() -> Bool {
            (get(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).contains { CFEqual(window, $0) }
                && get(window, kAXMinimizedAttribute) as? Bool != true
        }
        if action != "read" && !available() { throw await Focus.needed(pid) }
        let agent = a["agent"].string ?? "", color = a["color"].string ?? ""
        func mark(_ rect: CGRect, paused: Bool) async {
            guard Self.top() == pid, let front = self.window(app), CFEqual(front, window) else { return }
            let note = paused ? "Paused · Continue in Chrome" : a["why"].string ?? ""
            await ChromeMark.show(rect.intersection(box), [agent, note].filter { !$0.isEmpty }.joined(separator: " · "), color)
        }
        let area: AXUIElement, data: WebPage, handles: [AXUIElement]
        do {
            try WebPage.check(title + " " + (URL(string: url)?.path ?? ""))
            (area, data, handles) = try contents(window, url)
        } catch let error as Refusal {
            if error.description == WebPage.handoff.description { await mark(box, paused: true) }
            else if !available() { throw await Focus.needed(pid) }
            throw error
        }
        guard try await metadata("verify") == info, address(area) == url else { throw changed }
        try await still()
        if action == "read" {
            await mark(frame(area), paused: false)
            return [.text(title + "\n" + url + "\n\n" + data.summary)]
        }
        guard available() else { throw await Focus.needed(pid) }
        func focused() -> AXUIElement? {
            guard let active = element(get(app, kAXFocusedWindowAttribute)), CFEqual(active, window),
                  let e = element(get(app, kAXFocusedUIElementAttribute)),
                  CFEqual(e, area) || handles.contains(where: { CFEqual(e, $0) }) else { return nil }
            return e
        }
        if navigating {
            guard let before = focused() else { throw await Focus.needed(pid) }
            try await key(action == "next" ? "tab" : "shift+tab", pid)
            let end = ContinuousClock.now.advanced(by: .milliseconds(700))
            while ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(30))
                try await still()
                try await keyboard(pid)
                guard address(area) == url, let e = focused() else { throw changed }
                if !CFEqual(before, e), let i = handles.firstIndex(where: { CFEqual($0, e) }) {
                    var current = WebPage()
                    guard try collect(e, attributes(e), in: &current), current.controls.first == data.controls[i] else { throw changed }
                    return [.text("Focused “\(data.controls[i].name)”.")]
                }
            }
            throw Refusal("Chrome didn’t confirm where focus moved. Check the page before continuing.")
        }
        guard let marker = a["marker"].string, let name = a["into"].string ?? a["name"].string else { throw changed }
        let i: Int
        do { i = try data.find(name, field: a["into"].string != nil) }
        catch let error as Refusal {
            if error.description == WebPage.handoff.description { await mark(box, paused: true) }
            throw error
        }
        let e = handles[i], control = data.controls[i]
        guard get(e, kAXEnabledAttribute) as? Bool == true else { throw changed }
        if inspect {
            if targets.count >= 32 { targets.removeAll() }
            targets[marker] = Target(tab: tab, url: url, page: area, element: e, control: control)
            await mark(frame(e), paused: false)
            let result: JSON = ["label": .string(control.name), "link": .string(control.link)]
            return [.text(String(decoding: result.line, as: UTF8.self))]
        }
        guard let before = targets.removeValue(forKey: marker), before.tab == tab, before.url == url,
              before.control == control, CFEqual(before.page, area), CFEqual(before.element, e),
              control.name == a["label"].string, control.link == a["link"].string else { throw changed }
        // Chrome can acknowledge AXPress without acting. Use a single verified keystroke instead.
        let pressing = action == "press" && !control.field
        if pressing {
            try await keyboard(pid)
            guard let active = element(get(app, kAXFocusedWindowAttribute)), CFEqual(active, window) else { throw await Focus.needed(pid) }
            if focused().map({ CFEqual($0, e) }) != true {
                guard AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw changed }
                let end = ContinuousClock.now.advanced(by: .milliseconds(500))
                while focused().map({ CFEqual($0, e) }) != true {
                    guard ContinuousClock.now < end else { throw changed }
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
            try await still()
        }
        // The same native element can change while a tab or focus check is in flight.
        var fresh = WebPage()
        guard address(area) == url, try collect(e, attributes(e), in: &fresh),
              fresh.controls.first == control else { throw changed }
        if pressing {
            guard let current = focused(), CFEqual(current, e) else { throw changed }
            try await key(control.role == "AXLink" ? "return" : "space", pid)
            return [.text("Pressed “\(control.name)”. Read the page to confirm the result.")]
        }
        guard action == "type", control.field, let text = a["text"].string else { throw changed }
        // Address the exact element. Never send keystrokes to the focused app or change the clipboard.
        guard AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, text as CFString) == .success else {
            throw Refusal("Chrome doesn’t allow direct typing in that field.")
        }
        // Chrome acknowledges the write before its accessibility tree catches up. Never type twice.
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while get(e, kAXValueAttribute) as? String != text {
            guard ContinuousClock.now < deadline, address(area) == url else {
                throw Refusal("Chrome didn’t confirm the text. Check before typing again.")
            }
            try await Task.sleep(for: .milliseconds(40))
            try await still()
        }
        return [.text("Typed into “\(control.name)”.")]
    }

    private func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, size = CGSize.zero
        guard let a = get(e, kAXPositionAttribute), CFGetTypeID(a) == AXValueGetTypeID(),
              let b = get(e, kAXSizeAttribute), CFGetTypeID(b) == AXValueGetTypeID(),
              AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &size) else { return .zero }
        return CGRect(origin: p, size: size)
    }
    private func address(_ e: AXUIElement) -> String? { (get(e, kAXURLAttribute) as? URL)?.absoluteString }

    private static let pageAttributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                         kAXPlaceholderValueAttribute, kAXChildrenAttribute, kAXHelpAttribute, "AXDOMIdentifier"]
    private func attributes(_ e: AXUIElement) throws -> [CFTypeRef] {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, Self.pageAttributes as CFArray, [], &raw) == .success,
              let v = raw as? [CFTypeRef], v.count == Self.pageAttributes.count, v[0] is String else {
            throw Refusal("Chrome’s controls changed. Read the page again.")
        }
        return v
    }
    private func collect(_ e: AXUIElement, _ v: [CFTypeRef], in page: inout WebPage) throws -> Bool {
        let role = v[0] as! String
        let names = [2, 3, 4, 6].compactMap { v[$0] as? String }.filter { !$0.isEmpty }
        let name = names.first ?? ""
        let label = role == "AXStaticText" ? get(e, kAXValueAttribute) as? String ?? name : name
        let caption = role == "AXButton" ? get(e, kAXValueAttribute) as? String ?? "" : ""
        return try page.add(role, v[1] as? String ?? "", label, otherNames: Array(names.dropFirst()),
                            caption: caption, link: role == "AXLink" ? address(e) ?? "" : "", identifier: v[7] as? String ?? "")
    }
    private func contents(_ window: AXUIElement, _ url: String) throws -> (AXUIElement, WebPage, [AXUIElement]) {
        let unavailable = Refusal("Chrome hasn’t shown one complete page yet. Read it again when it’s ready.")
        var root: AXUIElement?, data = WebPage(), handles: [AXUIElement] = [], count = 0
        func visit(_ e: AXUIElement, _ depth: Int, _ inside: Bool) throws {
            count += 1
            guard count <= 5000, depth < 80 else { throw unavailable }
            let v = try attributes(e), role = v[0] as! String
            if role == "AXWebArea" {
                if inside { return } // embedded documents need their own approval
                guard root == nil, address(e) == url else { throw unavailable }
                root = e
            } else if inside {
                if try collect(e, v, in: &data) { handles.append(e) }
                if WebPage.Control.fields.contains(role) { return }
            }
            for child in v[5] as? [AXUIElement] ?? [] { try visit(child, depth + 1, inside || role == "AXWebArea") }
        }
        try visit(window, 0, false)
        guard let root else { throw unavailable }
        return (root, data, handles)
    }
    /// The request travels as an argument, never as part of the script, so a page or an agent can't add code to it.
    private func script(_ code: String, _ argument: String) async throws -> String {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-l", "JavaScript", "-e", code, argument]; p.standardOutput = out; p.standardError = err
                do { try p.run() } catch { return c.resume(throwing: error) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 30) { if p.isRunning { p.terminate() } }
                let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                if p.terminationStatus == 0 { c.resume(returning: String(decoding: o, as: UTF8.self)) }
                else { let t = String(decoding: e, as: UTF8.self); c.resume(throwing: Refusal(t.contains("-1743") ? "macOS hasn't let MacBridge use Chrome yet. The owner allows it in System Settings, Privacy & Security, Automation." : "Chrome didn't answer: \(t.suffix(200))")) }
            }
        }
    }
    private static let chromeScript = #"""
    function run(argv) {
      const a = JSON.parse(argv[0]), c = Application('Google Chrome');
      try {
        const open = [];
        c.windows().forEach((w) => { if (w.mode() === 'normal') w.tabs().forEach((t, i) => open.push({ w, t, i, id: w.id() + '-' + t.id() })); });
        if (a.action === 'tabs') return JSON.stringify({ tabs: open.map(o => {
          const url = o.t.url(), title = o.t.title();
          return url === o.t.url() ? { tab: o.id, title, url } : null;
        }).filter(Boolean) });
        if (a.action === 'open') {
          let w = c.windows().find(x => x.mode() === 'normal');
          if (!w) { c.Window().make(); w = c.windows().find(x => x.mode() === 'normal'); }
          const was = w.activeTabIndex(), before = w.tabs().map(t => t.id());
          w.tabs.push(c.Tab({ url: a.url }));
          const added = w.tabs().filter(t => !before.includes(t.id()));
          if (was) w.activeTabIndex = was;
          if (added.length !== 1) return JSON.stringify({ error: 'Chrome opened the page but its tab could not be identified.' });
          return JSON.stringify({ say: 'Opened. Tab ' + w.id() + '-' + added[0].id() });
        }
        const o = open.find((x) => x.id === a.tab); if (!o) return JSON.stringify({ error: 'There is no tab ' + a.tab + '. Use the action tabs.' });
        if (a.action === 'address') return JSON.stringify({ url: o.t.url() });
        const changed = JSON.stringify({ error: 'The page changed. Please check again.' });
        if (o.t.url() !== a.url || !/^https?:/.test(a.url)) return changed;
        if (a.action === 'close') { o.t.close(); return JSON.stringify({ say: 'Closed.' }); }
        if (a.action === 'select' && o.w.activeTabIndex() !== o.i + 1) {
          if (c.frontmost()) return JSON.stringify({focus:true});
          o.w.activeTabIndex = o.i + 1;
        }
        const bounds = o.w.bounds(), title = o.t.title();
        if (o.w.id() + '-' + o.w.activeTab().id() !== a.tab || o.t.url() !== a.url) return changed;
        if (c.windows().some(w => {
          if (w.id() === o.w.id()) return false;
          const b = w.bounds();
          return ['x', 'y', 'width', 'height'].every(k => Math.abs(bounds[k] - b[k]) <= 1) && w.name() === title;
        })) return changed;
        return JSON.stringify({ x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, title });
      } catch (e) {
        return JSON.stringify({ error: 'Chrome could not complete that step.' });
      }
    }
    """#
}
