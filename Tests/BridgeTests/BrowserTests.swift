import Foundation
import Testing
@testable import Bridge

private struct BrowserHands: Hands {
    let steps = Box<[String]>()
    let address: String
    func find(_ app: String) async -> (name: String, id: String)? { nil }
    func open(_ id: String) async throws -> String { "" }
    func label(_ id: String, _ element: String) async -> String? { nil }
    func look(_ id: String, picture: Bool) async throws -> [Content] { [] }
    func use(_ id: String, steps: [JSON], still: @Sendable () async throws -> Void) async throws -> [Content] { [] }
    func chrome(_ action: String, _ a: JSON, still: @MainActor @Sendable () throws -> Void) async throws -> [Content] {
        steps.value = (steps.value ?? []) + [action]
        let reply: JSON
        switch action {
        case "tabs": reply = ["tabs": [["tab": "1-2", "url": .string(address), "title": "Private"], ["tab": "1-3", "url": "https://example.test", "title": "Shared"]]]
        case "address": reply = ["url": .string(address)]
        case "inspect": reply = ["label": "Send now", "link": "https://other.test/next"]
        case "open": return [.text("Opened. Tab 1-2")]
        default:
            #expect(a["url"].string == address)
            #expect(a["tab"].string == "1-2")
            return [.text("Done")]
        }
        return [.text(String(decoding: reply.line, as: UTF8.self))]
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct BrowserTests {
    private func fixture(_ address: String) throws -> (World, BrowserHands, Agent) {
        var w = try World()
        let hands = BrowserHands(address: address)
        w.gate.allow("Ann", "com.google.Chrome", always: true)
        w.box = Toolbox(gate: w.gate, hands: hands, path: "")
        let agent = try #require(w.gate.agent("Ann"))
        try w.gate.setSiteRule(.free, origin: "https://example.test", for: agent)
        return (w, hands, agent)
    }

    @Test func sensitiveTabUsesReturnedID() async throws {
        let url = "https://mail.test/inbox"
        let (w, _, _) = try fixture(url)
        let open = Task { try await w.call("chrome", ["action": "open", "url": .string(url)]) }
        #expect(await w.answer(.yes).contains("Only this time"))
        let opened = try await open.value
        let tabs = try await w.call("chrome", ["action": "tabs"])
        #expect(tabs == "1-3  Shared  https://example.test")
        let tab = String(try #require(opened.split(separator: " ").last))
        let read = Task { try await w.call("chrome", ["action": "read", "tab": .string(tab), "url": "https://example.test"]) }
        #expect(await w.answer(.yes).contains("https://mail.test"))
        #expect(try await read.value == "Done")
    }

    @Test func forbiddenSiteStopsBeforeInspection() async throws {
        let (w, hands, agent) = try fixture("https://blocked.test/page")
        try w.gate.setSiteRule(.never, origin: "https://blocked.test", for: agent)
        await #expect(throws: Refusal.self) { try await w.call("chrome", ["action": "press", "name": "Next", "tab": "1-2"]) }
        #expect(hands.steps.value == ["address"])
    }

    @Test func tabNavigationStaysOnTheApprovedSite() async throws {
        let (w, hands, agent) = try fixture("https://example.test/form")
        for action in ["next", "previous"] {
            _ = try await w.call("chrome", ["action": .string(action), "tab":"1-2"])
        }
        #expect(hands.steps.value == ["address", "next", "address", "previous"])
        try w.gate.setSiteRule(.never, origin: "https://example.test", for: agent)
        for action in ["previous", "next", "key"] {
            await #expect(throws: Refusal.self) { try await w.call("chrome", ["action": .string(action), "tab":"1-2", "key":"return"]) }
        }
        #expect(hands.steps.value == ["address", "next", "address", "previous", "address", "address"])
    }

    @Test func revokingSourceCancelsDestinationGrant() async throws {
        let (w, hands, agent) = try fixture("https://example.test/work")
        let press = Task { try await w.call("chrome", ["action": "press", "name": "Next", "tab": "1-2"]) }
        let approval = await w.waits()
        try w.gate.setSiteRule(.never, origin: "https://example.test", for: agent)
        w.gate.answer(approval, .yes)
        await #expect(throws: Refusal.self) { try await press.value }
        #expect(w.gate.siteRule("https://other.test", for: agent) == nil)
        #expect(hands.steps.value == ["address", "inspect"])
    }

    @Test func nativeFieldsAreUniqueAndPrivateStepsStop() throws {
        var page = WebPage()
        _ = try page.add("AXTextField", "", "Search", identifier: "q")
        _ = try page.add("AXTextArea", "", "Search notes", identifier: "details")
        _ = try page.add("AXButton", "", "Search")
        #expect(try page.find("Search", field: true) == 0)
        #expect(try page.find("Search", field: false) == 2)
        #expect(throws: Refusal.self) { try page.find("Sea", field: true) }
        _ = try page.add("AXTextField", "", "Search")
        #expect(throws: Refusal.self) { try page.find("Search", field: true) }
        #expect(throws: Refusal.self) { try page.add("AXTextField", "AXSecureTextField", "") }
        for field in ["PIN", "One-time password", "Verification code", "Card number", "CAPTCHA"] {
            #expect(throws: Refusal.self) { try page.add("AXTextField", "", field) }
        }
        _ = try page.add("AXLink", "", "Go")
        #expect(throws: Refusal.self) { try page.find("Go", field: false) }
    }

    @Test func actualLabelAndLinkRequireSeparateApprovals() async throws {
        let (w, hands, agent) = try fixture("https://example.test/work")
        let press = Task { try await w.call("chrome", ["action": "press", "name": "now", "tab": "1-2", "label": "Next", "link": "https://example.test"]) }
        #expect(await w.answer(.yes).contains("https://other.test"))
        let final = await w.waits()
        #expect(final.quote == "Send now")
        #expect(w.gate.siteRule("https://other.test", for: agent) == .free)
        try w.gate.setSiteRule(.never, origin: "https://other.test", for: agent)
        w.gate.answer(final, .yes)
        await #expect(throws: Refusal.self) { try await press.value }
        #expect(hands.steps.value == ["address", "inspect"])
    }
}
