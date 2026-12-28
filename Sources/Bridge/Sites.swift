import Foundation

public enum SiteRule: String, Codable, Sendable, CaseIterable { case free, ask, never }

public enum Sites {
    public static let changed = Notification.Name("MacBridgeSitesChanged")

    /// Use Chrome's ASCII address. Never guess which host a malformed address meant.
    public static func origin(_ url: String) -> String? {
        guard !url.contains("\\"), let parts = URLComponents(string: url, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, let host = parts.percentEncodedHost?.lowercased(),
              !host.isEmpty, host.utf8.count <= 253 else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            var ip = in6_addr()
            guard inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &ip) == 1 else { return nil }
            var bytes = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &ip, &bytes, socklen_t(bytes.count)).map({ "[\(String(cString: $0))]" }) == host else { return nil }
        } else {
            for label in host.split(separator: ".", omittingEmptySubsequences: false) {
                guard (1...63).contains(label.utf8.count), label.first != "-", label.last != "-",
                      label.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
            }
        }
        let standard = scheme == "https" ? 443 : 80, port = parts.port ?? standard
        let authority = url.dropFirst(scheme.count + 3).prefix { !"/?#".contains($0) }.lowercased()
        guard (1...65535).contains(port), authority == host || authority == "\(host):\(port)" else { return nil }
        return "\(scheme)://\(host)" + (port == standard ? "" : ":\(port)")
    }

    public static func sensitive(_ origin: String) -> Bool {
        guard origin.hasPrefix("https://"), let host = URL(string: origin)?.host(), host.contains("."),
              host.last?.isLetter == true, !host.hasSuffix(".local"), !host.hasSuffix(".internal") else { return true }
        return ["xn--", "bank", "chase", "wellsfargo", "barclays", "hsbc", "hdfc", "icici", "sbi.", "citi.", "capitalone",
                "paypal", "stripe", "wise.com", "mail", "outlook", "proton", "icloud", "fastmail", "inbox.",
                "cloudflare", "amazonaws", "aws.amazon", "cloud.google", "azure", "digitalocean", "vercel", "netlify",
                "github", "gitlab", "admin.", "console.", "dashboard.", "accounts.", "login."].contains(where: host.contains)
    }
}

extension Gate {
    private typealias Rules = [String: [String: SiteRule]]
    private var siteFile: URL { URL(fileURLWithPath: folder).appending(path: "Websites.json") }
    private func websites(_ agent: Agent) throws -> (String, Rules) {
        guard trouble == nil, !folder.isEmpty, let id = agent.stableID,
              team.contains(where: { $0.stableID == id && !$0.makers.isEmpty }) else { throw Refusal("Choose a connected agent.") }
        return (id.uuidString, try readRules())
    }
    private func readRules() throws -> Rules {
        var info = stat()
        if lstat(siteFile.path, &info) != 0, errno == ENOENT { return [:] }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              let data = try? Data(contentsOf: siteFile), let rules = try? JSONDecoder().decode(Rules.self, from: data),
              rules.allSatisfy({ UUID(uuidString: $0.key)?.uuidString == $0.key && $0.value.keys.allSatisfy { Sites.origin($0) == $0 } })
        else { throw Refusal("The website rules couldn't be read. Access is blocked.") }
        return rules
    }

    /// An older writer dropped the card IDs. Every unidentified card gets the strictest
    /// unclaimed restrictions. No name, connection or previous grant proves identity.
    func recoverWebsiteRestrictions(for ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        var rules = try readRules(), restrictions: [String: SiteRule] = [:]
        let known = Set(team.compactMap { $0.stableID?.uuidString })
        for (key, list) in rules where !known.contains(key) {
            for (site, rule) in list where rule != .free && restrictions[site] != .never {
                restrictions[site] = rule
            }
        }
        guard !restrictions.isEmpty else { return }
        for id in ids { rules[id.uuidString] = restrictions }
        try saveRules(rules)
    }

    /// Tighten the surviving card before it gains connections. If a save fails, the cards stay apart.
    func combineWebsites(_ a: Agent, into b: Agent) throws {
        guard !folder.isEmpty, let source = a.stableID?.uuidString, let target = b.stableID?.uuidString else { return }
        var rules = try readRules()
        let left = rules[source] ?? [:], right = rules[target] ?? [:]
        var merged = right
        for site in Set(left.keys).union(right.keys) where left[site] != right[site] {
            merged[site] = left[site] == .never || right[site] == .never ? .never : .ask
        }
        guard merged != right else { return }
        rules[target] = merged
        try saveRules(rules)
    }

    public func siteRules(for agent: Agent) throws -> [String: SiteRule] {
        let (key, rules) = try websites(agent)
        var list = rules[key] ?? [:]
        for (site, rule) in list where rule == .free && Sites.sensitive(site) { list[site] = .ask }
        return list
    }

    public func siteRule(_ origin: String, for agent: Agent) -> SiteRule? {
        guard Sites.origin(origin) == origin, let list = try? siteRules(for: agent) else { return .never }
        if list[origin] == .never { return .never }
        return Sites.sensitive(origin) ? .ask : list[origin]
    }

    /// The caller obtains approval for any additional access before saving.
    public func setSiteRule(_ rule: SiteRule, origin: String, for agent: Agent) throws {
        guard Sites.origin(origin) == origin, rule != .free || !Sites.sensitive(origin),
              !folder.contains("/MacBridge-demo-") else { throw Refusal("That website can't use this rule.") }
        let (key, saved) = try websites(agent)
        var rules = saved
        rules[key, default: [:]][origin] = rule
        try saveRules(rules)
    }
    private func saveRules(_ rules: Rules) throws {
        try JSONEncoder().encode(rules).write(to: siteFile, options: .atomic)
        NotificationCenter.default.post(name: Sites.changed, object: self)
    }
}
