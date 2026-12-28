import AppKit
@preconcurrency import LocalAuthentication
import SwiftUI

enum SigningStep: String {
    case create, migrate, finish = "finish-migration", sign
    var reason: String {
        switch self {
        case .create: "create a signing identity for MacBridge"
        case .migrate: "protect the MacBridge signing password"
        case .finish: "verify the signing password and remove its old file"
        case .sign: "sign MacBridge"
        }
    }
}

// One fresh context from the embedded reader to the protected operation.
@MainActor func approved(_ context: LAContext, authenticate: (LAContext) async -> Bool,
                         perform: (LAContext) throws -> Void) async throws {
    defer { context.invalidate() }
    guard !Task.isCancelled, !context.interactionNotAllowed, await authenticate(context), !Task.isCancelled else { throw Stop.failed }
    context.interactionNotAllowed = true
    guard context.interactionNotAllowed, !Task.isCancelled else { throw Stop.failed }
    try perform(context)
}

#if !CHECK_TOUCH
@main @MainActor final class SigningCard: NSObject, NSApplicationDelegate, NSWindowDelegate {
    @MainActor @Observable fileprivate final class State {
        var sensor: LAContext?
        var done = false
    }
    private struct Prompt: View {
        let what: String, state: State
        let press: () -> Void, cancel: () -> Void
        var body: some View {
            TouchCard(what: what, sensor: state.sensor, done: state.done,
                      missed: state.sensor == nil, press: press, cancel: cancel)
        }
    }
    private let state = State()
    private var panel: Panel!
    private var request: SigningRequest!
    private var attempt: Task<Void, Never>?

    static func main() {
        let app = NSApplication.shared, delegate = SigningCard()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let request = try? SigningRequest(CommandLine.arguments),
              Bundle.main.bundleIdentifier == "com.inakhiya.macbridge.signing",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "MacBridge",
              let icon = NSImage(contentsOf: Look.file("AppIcon.icns")), icon.isValid else { exit(1) }
        self.request = request
        Look.loadFonts()
        NSApp.applicationIconImage = icon
        let prompt = Prompt(what: request.reason, state: state, press: { [weak self] in self?.read(request) },
                            cancel: { [weak self] in self?.stop() })
        panel = Panel(prompt, size: TouchCard.size, corner: 22)
        panel.delegate = self
        panel.center()
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(nil)
        if panel.isKeyWindow { read(request) }
        Task { @MainActor [weak self] in
            for _ in 0..<40 {
                guard let self, self.panel.isVisible, self.state.sensor == nil, !self.state.done else { return }
                if !self.panel.isKeyWindow { self.panel.makeKey(); self.panel.makeFirstResponder(nil) }
                if self.panel.isKeyWindow { self.read(request); return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func read(_ request: SigningRequest) {
        guard state.sensor == nil, !state.done, panel.isVisible else { return }
        if !panel.isKeyWindow { panel.makeKey() }
        guard state.sensor == nil, !state.done, panel.isKeyWindow else { return }
        let context = LAContext()
        state.sensor = context
        attempt = Task {
            do {
                try await approved(context, authenticate: { candidate in
                    guard state.sensor === candidate, panel.isKeyWindow else { return false }
                    let ok = await embeddedTouch(candidate, reason: request.reason) {
                        if state.sensor === candidate { state.done = true }
                    }
                    return ok && state.sensor === candidate && panel.isKeyWindow
                }, perform: { try signWithApproval($0, request) })
                print("MacBridge signing complete")
                exit(0)
            } catch {
                guard state.sensor === context else { return }
                // A missed finger can retry. Never repeat a protected operation.
                if state.done { stop() }
                reset()
            }
        }
    }

    private func reset() {
        let old = state.sensor
        state.sensor = nil; state.done = false
        attempt?.cancel(); attempt = nil
        old?.invalidate()
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if state.sensor == nil, !state.done, let request { read(request) }
    }
    func windowDidResignKey(_ notification: Notification) { reset() }
    func windowWillClose(_ notification: Notification) { stop() }
    private func stop() -> Never {
        reset()
        fputs("Signing stopped. Check your approval and the signing instructions.\n", stderr)
        exit(1)
    }
}
#endif
