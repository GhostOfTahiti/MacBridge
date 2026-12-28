import AppKit
import Bridge
import Carbon
@preconcurrency import LocalAuthentication
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Menu bar icon, main window, pop-ups, Touch ID, and knowing whether the owner is there.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let demo: String?
    private var gate: Gate!, desk: Desk!, door: Door!
    private var icon: NSStatusItem!, window: NSWindow?, menu: Panel?, popup: Panel?, popupAsk: Ask?, card: Panel?
    private var locked = false, clock: Timer?, chores: Timer?, outside: Any?
    private var tools: Toolbox!, caredFor = Date.distantPast
    private var rules: NSWindow?, details: RequestDetails?
    private let requests = NSMenu(title: "Request details")

    private let picture: String?
    init(demo: String?, picture: String?) { self.demo = demo; self.picture = picture }

    func applicationDidFinishLaunching(_ n: Notification) {
        if demo == nil, !Settle.down() { NSApp.terminate(nil); return }
        Look.loadFonts()
        if let demo, let picture, ["files", "hour", "folders", "websites", "chrome"].contains(demo) {
            Demo.picture(demo, to: picture, desk: Desk(Demo.gate(demo), demo: true))
            return
        }
        _ = Focus.shared
        if demo == nil, NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").count > 1 { NSApp.terminate(nil); return }
        gate = demo.map(Demo.gate) ?? Gate()
        desk = Desk(gate, demo: demo != nil); desk.listens = demo == nil; desk.touch = { [weak self] why in await self?.finger(why) ?? false }
        let tools = Toolbox(gate: gate, hands: MacHands(), path: Self.path())
        door = Door(gate: gate, tools: tools, version: Desk.version); self.tools = tools
        gate.onAsk = { [weak self] in self?.show($0) }
        gate.lastTouch = { .now.addingTimeInterval(-Self.quiet) }
        gate.onDeed = { [weak self] d in if self?.gate.agent(d.agent) != nil { self?.desk.stage.pass(d.agent) } }
        if demo == nil {
            tools.tidy(); care(); chores = .scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.care() } }
            keepThisVersion()
            do { try door.open() } catch { desk.say("\(error)") }
            let outside = Outside(door: door)
            gate.onOutside = { moved in Task { if moved { await outside.again() } else { await outside.sync() } } }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in Task { await outside.again() } }
            Task.detached { await outside.run() }
        }
        icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        icon.button?.target = self; icon.button?.action = #selector(toggleMenu); icon.button?.setAccessibilityLabel("MacBridge")
        watch(); drawIcon()
        clock = .scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.presence() } }
        let d = DistributedNotificationCenter.default()
        for (name, on) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            d.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.locked = on; self?.presence() } }
        }
        NSApp.mainMenu = menuBar()
        if let demo { Demo.play(demo, gate, desk); open(); window.map { Demo.act(demo, $0) }; if Demo.isPopup(demo) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.window?.orderOut(nil); self.gate.asks.first.map(self.show) } }; if demo == "menu" { window?.orderOut(nil); toggleMenu() }; if let picture { Task { await photograph(to: picture) } } }
        // Opening the app shows its window, unless a helper, an update or the login opened it.
        else if gate.team.isEmpty || !(CommandLine.arguments.contains("quiet") || atLogin) { open() }
    }
    /// Every few minutes: old versions go to the Trash, what's older than 30 days is cleared, and ways in that nobody uses are taken back.
    private func care() {
        tools.sweep()
        if caredFor.timeIntervalSinceNow < -21_600 { caredFor = .now; gate.forgetOldWays() }
    }
    /// So the next version can go back to this one.
    private func keepThisVersion() {
        let folder = gate.folder, here = Bundle.main.bundlePath
        guard here == Home.place, !FileManager.default.fileExists(atPath: "\(folder)/Versions/MacBridge \(Desk.version).app") else { return }
        Task.detached(priority: .utility) { try? Release.store(here, folder: folder) }
    }
    func applicationWillTerminate(_ n: Notification) { if demo == nil { tools?.sweep(closing: true) } }
    /// True when macOS opened MacBridge by itself after the owner logged in.
    private var atLogin: Bool { NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Only a person opens the window. A program that opens the app again gets nothing.
        if Focus.ownerActed(within: 2) { open() }
        return false
    }

    /// The owner's usual tool folders, so commands find the same tools that Terminal does.
    private static func path() -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lic", "print -rn -- \"MB:$PATH\""]; p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try? p.run(); DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { p.terminate() } }
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return s.components(separatedBy: "MB:").last.flatMap { $0.contains("/usr/bin") ? $0 : nil } ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }

    /// Demo only: saves a picture of its own window, for the README and for checking the look.
    private func photograph(to path: String) async {
        try? await Task.sleep(for: .seconds(demo == "gate" ? 7.5 : 4))
        guard CGPreflightScreenCaptureAccess() else { NSApp.terminate(nil); return }       // never asks: a picture isn't worth a pop-up
        let mine = [card, popup, menu, window?.attachedSheet, window].compactMap { $0 }.first { $0.isVisible }
        if let mine, let all = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false), let w = all.windows.first(where: { $0.windowID == CGWindowID(mine.windowNumber) }) {
            let c = SCStreamConfiguration(); c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2); c.showsCursor = false; c.ignoreShadowsSingleWindow = true
            if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
        }
        NSApp.terminate(nil)
    }

    // MARK: Touch ID

    /// True only after a real finger, read on our own card. A Mac without a sensor that works asks for its password in macOS's own window.
    private func finger(_ why: String) async -> Bool {
        if demo != nil, demo != "touch" { try? await Task.sleep(for: .seconds(1.1)); return true }
        guard card == nil else { return false }
        guard demo != nil || LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return await Desk.macOS(why) }
        closeMenu(); let p = Panel(TouchPanel().environment(desk), size: TouchPanel.size, corner: 22), was = NSApp.keyWindow, s = TouchPanel.size
        let over = [popup, window].compactMap { $0 }.first { $0.isVisible && !$0.isMiniaturized }?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: over.midX - s.width / 2, y: over.midY - s.height / 2)); p.onKey = { [weak self] in self?.desk.ownActive = $0 }; card = p
        if picture != nil { p.orderBack(nil) } else { p.makeKeyAndOrderFront(nil); p.makeFirstResponder(nil) }
        let ok = await desk.finger(why); p.onKey = { _ in }; p.orderOut(nil); card = nil; if was?.isVisible == true { was?.makeKey() }
        if popup == nil, let next = gate.asks.first { show(next) }      // it came in while the card was open
        return ok
    }

    // MARK: Is the owner there?

    /// Seconds since anyone touched the keyboard, mouse or trackpad.
    private static var quiet: Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) }
    private func presence() {
        guard demo == nil else { return }
        gate.away = locked || Self.quiet > 300 || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    // MARK: Windows

    func open() {
        closeMenu()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "MacBridge"; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false
            w.toolbar = NSToolbar(); w.toolbarStyle = .unified; w.titlebarSeparatorStyle = .none      // puts the three window buttons in line with ours
            w.backgroundColor = NSColor(Look.night); w.appearance = NSAppearance(named: .darkAqua); w.delegate = self
            let h = Host(rootView: Window().environment(gate).environment(desk).ignoresSafeArea()); h.sizingOptions = []; h.safeAreaRegions = []
            w.contentView = Fit(h); w.setContentSize(NSSize(width: 1180, height: 760)); w.center(); window = w
            w.collectionBehavior = .fullScreenPrimary      // the green button
        }
        if picture != nil { window?.orderBack(nil); window?.makeFirstResponder(nil); return }      // taking pictures never gets in the way
        NSApp.setActivationPolicy(.regular); NSApp.activate(); window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(nil)
        if popup != nil { closePopup() }
        syncDetails()
    }
    func windowDidBecomeKey(_ n: Notification) { if popup == nil { desk.active = true } }
    func windowDidResignKey(_ n: Notification) { if popup == nil { desk.active = false } }
    // In full screen the bar with the three buttons would lie over our own.
    func windowWillEnterFullScreen(_ n: Notification) { window?.toolbar?.isVisible = false }
    func windowWillExitFullScreen(_ n: Notification) { window?.toolbar?.isVisible = true }
    func windowWillClose(_ n: Notification) {
        rules?.orderOut(nil); details?.orderOut(nil); details = nil
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func permissions() {
        if rules == nil {
            let view = Permissions().environment(gate).environment(desk)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Permissions"; w.titlebarAppearsTransparent = true
            w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false
            w.backgroundColor = NSColor(Look.night); w.appearance = NSAppearance(named: .darkAqua)
            w.setContentSize(NSSize(width: 760, height: 507)); w.center(); rules = w
        }
        rules?.makeKeyAndOrderFront(nil)
    }

    // History can review several requests. A live sensor always belongs to just one.
    private var reviewingHistory: Bool { popup == nil && desk.page == .history && window?.isVisible == true }

    @objc private func review(_ item: NSMenuItem) {
        guard let ask = item.representedObject as? Ask, gate.asks.contains(where: { $0 === ask }),
              !gate.away, card == nil, reviewingHistory || (popupAsk ?? gate.asks.first) === ask else { return }
        presentDetails(ask)
    }

    private func presentDetails(_ ask: Ask) {
        details?.orderOut(nil)
        let panel = RequestDetails(ask, desk: desk, beside: popup ?? window, popup: popup != nil)
        details = panel
        if popup != nil { panel.orderFrontRegardless() } else { panel.orderFront(nil) }
    }

    private func syncDetails() {
        guard demo == nil else { return }
        requests.removeAllItems()
        let first = popupAsk ?? gate.asks.first
        for (i, ask) in gate.asks.enumerated() where reviewingHistory || ask === first {
            let item = requests.addItem(withTitle: "\(i + 1). \(ask.agent) · \(ask.title)", action: #selector(review(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = ask
        }
        let active = popup != nil || window?.isVisible == true && desk.page == .gate
        if gate.away || details?.ask.answer != nil || !reviewingHistory && (!active || details?.ask !== first) {
            details?.orderOut(nil); details = nil
        }
        guard !gate.away, card == nil, let first, first.answer == nil,
              first.fileReview != nil || first.full.count > 4000,
              active,
              details?.ask !== first else { return }
        presentDetails(first)
    }

    private func show(_ a: Ask) {
        drawIcon()
        if gate.away || demo.map({ !Demo.isPopup($0) }) == true { return }
        if picture == nil { NSSound(named: "Glass")?.play() }
        if card != nil { return }
        if let window, window.isKeyWindow { desk.page = .gate; return }
        guard popup == nil else { return }
        popupAsk = a; desk.popupOpen = true; desk.stopListening()
        let p = Panel(AskPanel(ask: a).environment(gate).environment(desk), size: AskPanel.size(a), corner: 22)
        p.allowsToolTipsWhenApplicationIsInactive = true      // rest the pointer on the text to read all of it
        if let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: s.midX - AskPanel.size(a).width / 2, y: s.maxY - AskPanel.size(a).height - 80)) }
        p.onKey = { [weak self] in self?.desk.active = $0 }
        p.passesKeysOn = true; p.orderFrontRegardless(); popup = p; desk.active = false
        syncDetails()
        // macOS only reads a finger for the window that has the keyboard. So the pop-up takes it at a quiet moment,
        // hands every key on to the app the owner is in, and gives it back for passwords and dictation.
        Task { [weak self, weak p] in
            while let self, let p, self.popup === p, a.answer == nil {
                if !p.isVisible || !p.occlusionState.contains(.visible) { p.orderFrontRegardless() }      // a request always stays in front
                let busy = Focus.ownerIsBusy
                if p.isKeyWindow { if IsSecureEventInputEnabled() || busy && !Focus.ownerActed(within: 0.8) { p.giveKeysBack() } }
                else if !busy, !self.desk.asking, AXIsProcessTrusted() || !Focus.ownerActed(within: 3) { p.makeKey(); p.makeFirstResponder(nil) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        Task { [weak self] in
            while a.answer == nil { try? await Task.sleep(for: .milliseconds(200)); if self?.popupAsk !== a { return } }
            try? await Task.sleep(for: .seconds(1.8))
            guard let self, self.popupAsk === a else { return }
            self.closePopup(); if let next = self.gate.asks.first { self.show(next) }
        }
    }
    private func closePopup() { details?.orderOut(nil); details = nil; popup?.orderOut(nil); popup = nil; popupAsk = nil; desk.popupOpen = false; desk.active = window?.isKeyWindow ?? false }

    @objc private func toggleMenu() {
        if menu != nil { return closeMenu() }
        let p = Panel(MenuPanel(open: { [weak self] in self?.open() }).environment(gate).environment(desk), size: nil, corner: 18)
        // Under the icon. If the menu bar is too full to show the icon, the top right corner.
        if let screen = NSScreen.main?.visibleFrame {
            let r = icon.button.flatMap { b in b.window?.convertToScreen(b.frame) }, seen = r.map { $0.minY > screen.midY } ?? false
            let x = seen ? r!.midX - 180 : screen.maxX, y = seen ? r!.minY : screen.maxY
            p.setFrameOrigin(NSPoint(x: min(max(x, screen.minX + 12), screen.maxX - 372), y: y - p.frame.height - 6))
        }
        p.makeKeyAndOrderFront(nil); p.makeFirstResponder(nil); menu = p
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.closeMenu() } }
    }
    private func closeMenu() { menu?.orderOut(nil); menu = nil; if let outside { NSEvent.removeMonitor(outside) }; outside = nil }

    // MARK: Menu bar icon

    /// Redraws the icon whenever the gate or the requests change.
    private func watch() {
        withObservationTracking { _ = (gate.shut, gate.asks.count, gate.away, desk.page) } onChange: { [weak self] in Task { @MainActor in self?.drawIcon(); self?.syncDetails(); self?.watch() } }
    }
    /// The logo in its own colours, so it reads on a light and on a dark menu bar. The moon turns amber when
    /// somebody needs a yes, and grey behind a bar when the gate is shut.
    private func drawIcon() {
        let shut = gate.shut, waiting = !gate.asks.isEmpty && !shut, logo = Look.smallGate
        let moon = shut ? [0x968FAA, 0x6E6782] : waiting ? [0xFFE2AA, 0xF0AE55] : [0xF0E9FF, 0xC6AFFB]
        icon.button?.image = NSImage(size: NSSize(width: 21, height: 18), flipped: false) { r in
            let m = NSRect(x: r.midX - 8.75, y: 0.25, width: 17.5, height: 17.5)
            NSGradient(colors: moon.map(NSColor.init(rgb:)))?.draw(in: NSBezierPath(ovalIn: m), angle: -90)
            logo.draw(in: NSRect(x: r.midX - 7.5, y: r.midY - 6.4, width: 15, height: 12.7))
            if shut { NSColor(rgb: 0xF0AE55).set(); NSBezierPath(roundedRect: NSRect(x: 0.5, y: r.midY - 1.2, width: r.width - 1, height: 2.4), xRadius: 1.2, yRadius: 1.2).fill() }
            return true
        }
    }

    private func menuBar() -> NSMenu {
        let m = NSMenu(), a = NSMenuItem(), e = NSMenuItem(), w = NSMenuItem(); [a, e, w].forEach(m.addItem)
        a.submenu = NSMenu(); a.submenu?.addItem(withTitle: "Hide MacBridge", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"); a.submenu?.addItem(withTitle: "Close the window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")      // agents keep working
        let settings = NSMenuItem(title: "Permissions…", action: #selector(permissions), keyEquivalent: ",")
        settings.target = self; a.submenu?.insertItem(settings, at: 0)
        let reader = NSMenuItem(title: "Request details", action: nil, keyEquivalent: "")
        reader.submenu = requests; a.submenu?.insertItem(reader, at: 1)
        let stop = NSMenuItem(title: "Stop MacBridge and every agent", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); stop.keyEquivalentModifierMask = [.command, .option]; a.submenu?.addItem(stop)
        e.submenu = NSMenu(title: "Edit"); for (t, s, k) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] { e.submenu?.addItem(withTitle: t, action: Selector(s), keyEquivalent: k) }
        w.submenu = NSMenu(title: "Window"); w.submenu?.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); w.submenu?.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let full = NSMenuItem(title: "Full screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); full.keyEquivalentModifierMask = [.command, .control]; w.submenu?.addItem(full)
        return m
    }
}

/// SwiftUI content that also reacts to the first click while the window is in the background.
private final class Host<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

/// Holds the 1180 by 760 design in full screen. On a much bigger screen it grows. On a slightly bigger one it stays
/// at its own size, because that's sharper. The water always reaches the bottom.
private final class Fit: NSView {
    private let inside: NSView
    init(_ v: NSView) { inside = v; super.init(frame: NSRect(x: 0, y: 0, width: 1180, height: 760)); addSubview(v) }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let fits = min(bounds.width / 1180, bounds.height / 760), s = fits < 1.15 ? 1 : fits, size = NSSize(width: 1180 * s, height: 760 * s)
        inside.frame = NSRect(x: (bounds.width - size.width) / 2, y: 0, width: size.width, height: size.height)
        inside.setBoundsSize(NSSize(width: 1180, height: 760))
    }
}

/// A small window without a title bar, for the pop-up and the menu.
final class Panel: NSPanel {
    init<V: View>(_ view: V, size: NSSize?, corner: CGFloat) {
        let host = Host(rootView: view.clipShape(.rect(cornerRadius: corner)).overlay { RoundedRectangle(cornerRadius: corner).strokeBorder(.white.opacity(0.09)) })
        super.init(contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = host; isOpaque = false; backgroundColor = .clear; hasShadow = true; level = .statusBar; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .none
        title = "MacBridge"
    }
    override var canBecomeKey: Bool { true }
    var onKey: (Bool) -> Void = { _ in }
    /// Keys typed while this is up belong to the app underneath. They go straight there and are never kept.
    var passesKeysOn = false
    override func sendEvent(_ e: NSEvent) {
        if passesKeysOn, [.keyDown, .keyUp, .flagsChanged].contains(e.type) {
            if let app = NSWorkspace.shared.frontmostApplication, app != .current, AXIsProcessTrusted() { e.cgEvent?.copy()?.postToPid(app.processIdentifier) } else { giveKeysBack() }
            return
        }
        super.sendEvent(e)
    }
    func giveKeysBack() { orderOut(nil); orderFrontRegardless() }
    override func becomeKey() { super.becomeKey(); onKey(true) }
    override func resignKey() { super.resignKey(); onKey(false) }
}
