import Foundation

/// Websites that turn a scene on. A rule is a plain host such as "netflix.com", which also covers its
/// subdomains. A more specific rule ("meet.google.com") wins over a general one ("google.com").
nonisolated enum WebsiteRule {
    /// Turns what was typed or pasted ("https://www.netflix.com/browse") into a rule. Nil if it isn't a website.
    static func normalize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let url = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let host = host(of: url), host.contains("."), !host.hasPrefix("."), !host.contains("..") else { return nil }
        return host
    }

    /// The host of a web page, without "www.". Nil for anything that isn't http(s), such as the start page.
    static func host(of url: String) -> String? {
        guard let url = URL(string: url), url.scheme == "https" || url.scheme == "http",
              var host = url.host()?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.isEmpty ? nil : host
    }

    static func matches(_ rule: String, host: String) -> Bool {
        host == rule || host.hasSuffix("." + rule)
    }

    /// The scene for a website, picking the most specific rule.
    static func scene(for host: String, in scenes: [KnobbScene]) -> KnobbScene? {
        var best: (scene: KnobbScene, length: Int)?
        for scene in scenes {
            for rule in scene.websites ?? [] where matches(rule, host: host) && rule.count > best?.length ?? 0 {
                best = (scene, rule.count)
            }
        }
        return best?.scene
    }
}
