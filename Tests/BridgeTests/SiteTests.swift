import Foundation
import Testing
@testable import Bridge

@Suite struct SiteTests {
    @Test func exactOrigins() async throws {
        for bad in ["file:///tmp", "chrome://settings", "https://u:p@host", "https://a\\@host", "https://host:",
                    "https://host:0", "https://host:65536", "https://host:999999999999999999999", "https://a..b", "https://%41.com",
                    "https://a.com.", "https://[not-an-ip]", "//example.com", "data:text/plain,abc"] {
            #expect(Sites.origin(bad) == nil)
        }
        #expect(Sites.origin("http://[::1]:80/a") == "http://[::1]")
        try await forAll(1000) { dice, _ in
            let secure = dice.chance(2), scheme = secure ? "https" : "http"
            let host = "s\(dice.upTo(5000)).example", port = dice.chance(2) ? (secure ? 443 : 80) : 1024 + dice.upTo(60000)
            let expected = scheme + "://" + host + (port < 1024 ? "" : ":\(port)")
            let url = "\(scheme)://\(host.uppercased()):\(port)/p?q=https://other.example#top"
            guard Sites.origin(url) == expected, Sites.origin(expected) == expected else { return url }
            return nil
        }
    }

    @MainActor @Test func rulesStayWithOneCard() throws {
        let w = try World(), g = w.gate, site = "https://docs.example"
        let agent = g.team[0]
        #expect(g.siteRule(site, for: agent) == nil)
        try g.setSiteRule(.free, origin: site, for: agent)
        #expect(g.siteRule(site, for: agent) == .free)
        #expect(g.siteRule(site + ":8080", for: agent) == nil)
        #expect(g.siteRule("https://sub.docs.example", for: agent) == nil)
        #expect(g.siteRule(site + "/path", for: agent) == .never)
        g.change(agent.id) { $0.name = "Renamed" }
        let reopened = Gate(folder: g.folder, person: g.person)
        #expect(reopened.siteRule(site, for: reopened.team[0]) == .free)
        let removed = g.team[0]
        g.remove(removed)
        g.update(removed)
        #expect(g.siteRule(site, for: removed) == .never)
        #expect(g.siteRule(site, for: g.team[0]) == nil)
        #expect(throws: Refusal.self) { try g.setSiteRule(.free, origin: site, for: removed) }
    }

    @MainActor @Test func sensitiveAndDamagedRulesStayClosed() throws {
        let w = try World(), g = w.gate, a = g.team[0]
        for site in ["https://mail.example", "https://secure.bank.example", "https://dash.cloudflare.com",
                     "https://console.aws.amazon.com", "http://docs.example", "https://localhost", "https://127.0.0.1"] {
            #expect(g.siteRule(site, for: a) == .ask)
            #expect(throws: Refusal.self) { try g.setSiteRule(.free, origin: site, for: a) }
            try g.setSiteRule(.never, origin: site, for: a)
            #expect(g.siteRule(site, for: a) == .never)
        }
        let file = URL(fileURLWithPath: g.folder + "/Websites.json")
        let broken = Data("{".utf8)
        try broken.write(to: file, options: .atomic)
        #expect(g.siteRule("https://docs.example", for: a) == .never)
        #expect(throws: Refusal.self) { try g.setSiteRule(.free, origin: "https://docs.example", for: a) }
        #expect(try Data(contentsOf: file) == broken)
    }
}
