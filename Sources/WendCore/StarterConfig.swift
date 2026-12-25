import Foundation

/// The file `wend init` writes when there is none (SPEC §4.1, hard rule 6).
public enum StarterConfig {
    public static func text(browsers: [InstalledBrowser], previousDefault: String?) -> String {
        var installed = browsers.filter { !Wend.isWend($0.bundleID) }
        if installed.isEmpty { installed = [InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: [])] }

        var used: Set<String> = []
        func unique(_ base: String) -> String {
            var id = base
            var n = 2
            while !used.insert(id).inserted {
                id = "\(base)-\(n)"
                n += 1
            }
            return id
        }

        var lines: [String] = []
        var fallback: String?
        var first: String?
        for browser in installed {
            let base = slug(browser.name, or: "browser")
            let id = unique(base)
            first = first ?? id
            if let previousDefault, browser.bundleID.caseInsensitiveCompare(previousDefault) == .orderedSame { fallback = id }
            lines.append("    { id: \(quote(id)), browser: \(quote(browser.bundleID)) },")
            guard let profiles = browser.profiles, profiles.count > 1 else { continue }
            for profile in profiles {
                let profileID = unique("\(base)-\(slug(profile.name, or: "profile"))")
                lines.append("    { id: \(quote(profileID)), browser: \(quote(browser.bundleID)), profile: \(quote(profile.directory)) },")
            }
        }

        return """
            // Wend config. `wend explain <url>` shows how a link is routed; `wend validate` checks this file.
            {
              version: 1,
              fallback: \(quote(fallback ?? first ?? "safari")),
              unmatched: "ask",
              clean: { tracking: true },

              targets: [
            \(lines.joined(separator: "\n"))

                // Slack and Telegram: uncomment a target here and its rule below.
                // { id: "slack", app: "com.tinyspeck.slackmacgap", rewrite: "slack" },
                // { id: "telegram", app: "com.tdesktop.Telegram", rewrite: "telegram" },
              ],

              rules: [
                // { name: "Slack", host: "*.slack.com", open: "slack" },
                // { name: "Telegram", host: "t.me", open: "telegram" },
                // { name: "Acme tools", host: ["*.acme.atlassian.net", "gitlab.acme.io"], open: \(quote(first ?? "safari")) },
              ],
            }

            """
    }

    /// Never replaces an existing file.
    public static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
    }

    static func slug(_ name: String, or fallback: String) -> String {
        var result = ""
        for scalar in name.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else if !result.isEmpty, !result.hasSuffix("-") {
                result += "-"
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? fallback : result
    }

    static func quote(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
