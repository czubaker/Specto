import WebKit

extension WebKitManager {
    /// The sites an extension's manifest names for its content scripts.
    @available(macOS 15.4, *)
    static func contentScriptMatchPatterns(from manifest: [AnyHashable: Any]) -> [WKWebExtension.MatchPattern] {
        guard let contentScripts = manifest["content_scripts"] as? [[String: Any]] else {
            return []
        }

        var patterns: [WKWebExtension.MatchPattern] = []
        var seen = Set<String>()

        for contentScript in contentScripts {
            guard let matches = contentScript["matches"] as? [String] else { continue }
            for match in matches where seen.insert(match).inserted {
                guard let pattern = try? WKWebExtension.MatchPattern(string: match) else { continue }
                patterns.append(pattern)
            }
        }

        return patterns
    }
}
