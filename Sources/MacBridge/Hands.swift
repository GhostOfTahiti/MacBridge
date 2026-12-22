import AppKit
import ApplicationServices
import Bridge
@preconcurrency import ScreenCaptureKit

/// Sees and uses other apps through macOS's own accessibility system, mostly without bringing them to the front.
actor MacHands: Hands {
    private struct Thing { let element: AXUIElement, role: String, label: String, frame: CGRect, secret: Bool }
    private var things: [String: [String: Thing]] = [:]     // app id → e1, e2 … from the last look

    func find(_ app: String) async -> (name: String, id: String)? {
        await MainActor.run {
            let w = NSWorkspace.shared, want = app.lowercased().replacingOccurrences(of: ".app", with: "")
            if let r = w.runningApplications.first(where: { $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == want || $0.bundleIdentifier?.lowercased() == want) }), let id = r.bundleIdentifier { return (r.localizedName ?? app, id) }
            let places = ["/Applications/\(app).app", "/System/Applications/\(app).app", "/System/Applications/Utilities/\(app).app", NSHomeDirectory() + "/Applications/\(app).app"]
            guard let u = places.first(where: { FileManager.default.fileExists(atPath: $0) }).map({ URL(fileURLWithPath: $0) }) ?? w.urlForApplication(withBundleIdentifier: app), let id = Bundle(url: u)?.bundleIdentifier else { return nil }
            return (u.deletingPathExtension().lastPathComponent, id)
        }
    }
    func label(_ id: String, _ element: String) async -> String? { things[id]?[element]?.label }

    /// The running app. If it isn't there yet it opens behind the owner's windows: in sight, never in the way.
    private func process(_ id: String) async throws -> pid_t {
        func running() -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier }
        await Focus.shared.hold(id)
        if let p = running() { return p }
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw Refusal("That app isn't installed.") }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false     // its window opens behind what the owner is doing
        _ = try await NSWorkspace.shared.openApplication(at: u, configuration: c)
        for _ in 0..<30 { if let p = running() { try await Task.sleep(for: .seconds(1)); return p }; try await Task.sleep(for: .milliseconds(200)) }
        throw Refusal("That app didn't open.")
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

    private func list(_ id: String, _ pid: pid_t) throws -> (title: String, lines: [String]) {
        guard AXIsProcessTrusted() else { throw Refusal("MacBridge can't see into apps yet. The owner turns it on in MacBridge, Setup, \"Press buttons in apps\".") }
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 3)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)     // Electron apps stay silent without this
        guard let top = window(app) else { return ("no open window", []) }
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
        return ((get(top, kAXTitleAttribute) as? String) ?? "", lines)
    }

    func look(_ id: String, picture: Bool) async throws -> [Content] {
        let pid = try await process(id), l = try list(id, pid)
        var out: [Content] = [.text("Window: \(l.title)\n" + l.lines.joined(separator: "\n"))]
        if picture { do { out.append(try await shot(pid)) } catch { out.append(.text((error as? Refusal)?.description ?? "No picture: \(error.localizedDescription)")) } }
        return out
    }
    private func shot(_ pid: pid_t) async throws -> Content {
        guard CGPreflightScreenCaptureAccess() else { throw Refusal("No picture: the owner hasn't turned on \"See your apps\" in MacBridge, Setup.") }
        let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let w = all.windows.filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 }).max(by: { ($0.isOnScreen ? 1e9 : 0) + $0.frame.width * $0.frame.height < ($1.isOnScreen ? 1e9 : 0) + $1.frame.width * $1.frame.height }) else { throw Refusal("No picture: it has no open window.") }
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
            do {
                if let p = s["press"].string { try await press(try thing(id, p), pid) }
                else if let t = s["type"].string { try await type(t, into: try s["into"].string.map { try thing(id, $0) }, pid) }
                else if let k = s["key"].string { try key(k, pid) }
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
        let at = CGPoint(x: t.frame.midX, y: t.frame.midY)
        for k in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: k, mouseCursorPosition: at, mouseButton: .left)?.postToPid(pid); try await Task.sleep(for: .milliseconds(40)) }
    }
    private func type(_ text: String, into t: Thing?, _ pid: pid_t) async throws {
        if let t {
            guard !t.secret else { throw Refusal("agents never type passwords.") }
            AXUIElementSetAttributeValue(t.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if AXUIElementSetAttributeValue(t.element, kAXSelectedTextAttribute as CFString, text as CFString) == .success, (get(t.element, kAXValueAttribute) as? String)?.contains(text) == true { return }
            if AXUIElementSetAttributeValue(t.element, kAXValueAttribute as CFString, text as CFString) == .success { return }
        }
        let units = Array(text.utf16)
        for at in stride(from: 0, to: units.count, by: 18) {
            let part = Array(units[at..<min(at + 18, units.count)])
            for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down); e?.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part); e?.postToPid(pid) }
            try await Task.sleep(for: .milliseconds(12))
        }
    }
    private static let codes: [String: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121]
    private func key(_ k: String, _ pid: pid_t) throws {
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

    func chrome(_ action: String, _ a: JSON) async throws -> [Content] {
        _ = try await process("com.google.Chrome")
        let ask = JSON.object(["action": .string(action), "tab": a["tab"], "url": a["url"], "name": a["name"], "into": a["into"], "text": a["text"]])
        let raw = try await script(Self.chromeScript, String(decoding: ask.line, as: UTF8.self))
        guard let r = JSON.parse(Data(raw.utf8)) else { throw Refusal("Chrome gave no answer.") }
        if let e = r["error"].string {
            if e.contains("AppleScript is turned off") || e.contains("JavaScript through AppleScript") { throw Refusal("Chrome keeps pages closed to other apps. The owner turns on View, Developer, \"Allow JavaScript from Apple Events\" in Chrome once.") }
            throw Refusal(e)
        }
        return [.text(r["say"].string ?? "Done.")]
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
      const page = function (a) {
        const seen = (e) => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.display !== 'none'; };
        const words = (e) => (e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].innerText) || e.innerText || e.placeholder || e.value || e.title || e.name || '').trim().replace(/\s+/g, ' ').slice(0, 100);
        const pressable = () => [...document.querySelectorAll('a[href],button,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],input[type=submit],input[type=button],input[type=checkbox],input[type=radio],summary')].filter(seen);
        const fields = () => [...document.querySelectorAll('input:not([type=hidden]):not([type=submit]):not([type=button]):not([type=checkbox]):not([type=radio]),textarea,select,[contenteditable=true],[role=textbox]')].filter(seen);
        const pick = (list, want) => { const w = want.trim().toLowerCase(), t = list.map((e) => [e, words(e).toLowerCase()]); const x = t.filter((p) => p[1] === w); const y = x.length ? x : t.filter((p) => p[1].includes(w)); return y.length ? y[0][0] : null; };
        if (a.action === 'read') return { say: document.title + '\n' + location.href + '\n\n' + (document.body ? document.body.innerText : '').slice(0, 60000) + '\n\nButtons and links: ' + [...new Set(pressable().map(words).filter(Boolean))].slice(0, 150).join(' | ') + '\nFields: ' + fields().map(words).filter(Boolean).slice(0, 40).join(' | ') };
        if (a.action === 'press') { const e = pick(pressable(), a.name); if (!e) return { error: 'There is nothing called "' + a.name + '" on the page.' }; const n = words(e); e.scrollIntoView({ block: 'center' }); e.click(); return { say: 'Pressed "' + n + '".' }; }
        if (a.action === 'type') {
          const e = pick(fields(), a.into || ''); if (!e) return { error: 'There is no field called "' + a.into + '".' };
          if (e.type === 'password' || /cc-|card|cvc|cvv|otp|one-time/i.test((e.autocomplete || '') + ' ' + (e.name || '') + ' ' + (e.id || ''))) return { error: 'Agents never type passwords, codes or card numbers.' };
          e.focus();
          if (e.isContentEditable) document.execCommand('insertText', false, a.text);
          else { const p = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement : e.tagName === 'SELECT' ? HTMLSelectElement : HTMLInputElement; Object.getOwnPropertyDescriptor(p.prototype, 'value').set.call(e, a.text); e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }
          return { say: 'Typed into "' + words(e) + '".' };
        }
      };
      try {
        const open = [];
        c.windows().forEach((w) => { if (w.mode() !== 'incognito') w.tabs().forEach((t, i) => open.push({ w, t, i, id: w.id() + '-' + t.id() })); });
        if (a.action === 'tabs') return JSON.stringify({ say: open.map((o) => o.id + '  ' + o.t.title() + '  ' + o.t.url()).join('\n') || 'No open tabs.' });
        if (a.action === 'open') { let w = c.windows().find((x) => x.mode() !== 'incognito'); if (!w) { c.Window().make(); w = c.windows().find((x) => x.mode() !== 'incognito'); } const was = w.activeTabIndex(); const t = c.Tab({ url: a.url }); w.tabs.push(t); const n = w.tabs[w.tabs.length - 1]; if (was) w.activeTabIndex = was; return JSON.stringify({ say: 'Opened. Tab ' + w.id() + '-' + n.id() }); }
        const o = open.find((x) => x.id === a.tab); if (!o) return JSON.stringify({ error: 'There is no tab ' + a.tab + '. Use the action tabs.' });
        if (a.action === 'close') { o.t.close(); return JSON.stringify({ say: 'Closed.' }); }
        if (!/^https?:/.test(o.t.url())) return JSON.stringify({ error: 'That tab is not a web page.' });
        return o.t.execute({ javascript: 'JSON.stringify((' + page.toString() + ')(' + JSON.stringify(a) + '))' }) || JSON.stringify({ error: 'The page gave no answer.' });
      } catch (e) { return JSON.stringify({ error: String(e.message || e) }); }
    }
    """#
}
