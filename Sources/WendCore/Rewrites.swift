import Foundation

/// SPEC §5.3: a link turned into the native app's own URL, or `nil` when the rewrite does not apply and the
/// original link goes to `else`. `slackTeams` maps a workspace domain to its team id.
public func rewrite(_ link: Link, _ kind: Rewrite, slackTeams: [String: String]) -> URL? {
    switch kind {
    case .slack: SlackRewrite.apply(link, teams: slackTeams)
    case .telegram: TelegramRewrite.apply(link)
    }
}

/// `/a/b/` → `["a", "b"]`; `nil` for empty segments in the middle.
private func segments(_ path: String) -> [Substring]? {
    guard path.hasPrefix("/") else { return path.isEmpty ? [] : nil }
    var rest = path.dropFirst()
    if rest.hasSuffix("/") { rest = rest.dropLast() }
    guard !rest.isEmpty else { return [] }
    let parts = rest.split(separator: "/", omittingEmptySubsequences: false)
    return parts.contains(where: \.isEmpty) ? nil : parts
}

private func all(_ text: Substring, in set: CharacterSet) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy(set.contains)
}

private let digits = CharacterSet(charactersIn: "0123456789")
private let upperAlphanumerics = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

enum SlackRewrite {
    static func apply(_ link: Link, teams: [String: String]) -> URL? {
        guard let parts = segments(link.receivedPath) else { return nil }
        if link.host == "app.slack.com" {
            guard parts.count == 3, parts[0] == "client", isTeam(parts[1]),
                  teams.values.contains(String(parts[1])), isConversation(parts[2]) else { return nil }
            return build(team: String(parts[1]), id: String(parts[2]), message: nil, thread: nil)
        }
        guard link.host.hasSuffix(".slack.com") else { return nil }
        let sub = link.host.dropLast(".slack.com".count)
        guard !sub.isEmpty, !sub.contains("."),
              let team = teams.first(where: { $0.key.lowercased() == sub })?.value, isTeam(team[...]),
              parts.count == 2 || parts.count == 3, parts[0] == "archives", isConversation(parts[1]) else { return nil }
        var message: String?
        if parts.count == 3 {
            let permalink = parts[2]
            guard permalink.hasPrefix("p"), permalink.count == 17, all(permalink.dropFirst(), in: digits) else { return nil }
            let number = permalink.dropFirst()
            message = "\(number.prefix(10)).\(number.suffix(6))"
        }
        var thread: String?
        for item in (link.query ?? "").split(separator: "&") where item.hasPrefix("thread_ts=") {
            let value = item.dropFirst("thread_ts=".count)
            let halves = value.split(separator: ".", omittingEmptySubsequences: false)
            guard halves.count == 2, halves[0].count == 10, halves[1].count == 6,
                  all(halves[0], in: digits), all(halves[1], in: digits) else { return nil }
            thread = String(value)
        }
        return build(team: team, id: String(parts[1]), message: message, thread: thread)
    }

    private static func isTeam(_ text: Substring) -> Bool {
        text.hasPrefix("T") && text.count > 2 && all(text, in: upperAlphanumerics)
    }

    private static func isConversation(_ text: Substring) -> Bool {
        guard let first = text.first, "CDG".contains(first), text.count > 2 else { return false }
        return all(text, in: upperAlphanumerics)
    }

    private static func build(team: String, id: String, message: String?, thread: String?) -> URL? {
        var text = "slack://channel?team=\(team)&id=\(id)"
        if let message { text += "&message=\(message)" }
        if let thread { text += "&thread_ts=\(thread)" }
        return URL(string: text)
    }
}

enum TelegramRewrite {
    static let reserved: Set<String> = ["s", "c", "share", "addstickers", "addemoji", "addtheme", "joinchat", "proxy",
                                        "socks", "iv", "login", "invoice", "boost", "bg", "confirmphone", "setlanguage"]
    private static let nameTail = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")
    private static let letters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let hashCharacters = nameTail.union(CharacterSet(charactersIn: "-"))

    static func apply(_ link: Link) -> URL? {
        // A query (`?start=` for bots, `?comment=`) or fragment would be lost in tg://; the browser keeps it.
        guard link.host == "t.me", link.query == nil, link.url.fragment == nil, let parts = segments(link.receivedPath) else { return nil }
        switch parts.count {
        case 1 where parts[0].hasPrefix("+"):
            return invite(parts[0].dropFirst())
        case 1 where isName(parts[0]):
            return URL(string: "tg://resolve?domain=\(parts[0])")
        case 2 where parts[0] == "joinchat":
            return invite(parts[1])
        case 2 where isName(parts[0]) && isNumber(parts[1]):
            return URL(string: "tg://resolve?domain=\(parts[0])&post=\(parts[1])")
        case 3 where parts[0] == "c" && isNumber(parts[1]) && isNumber(parts[2]):
            return URL(string: "tg://privatepost?channel=\(parts[1])&post=\(parts[2])")
        default:
            return nil
        }
    }

    /// `[A-Za-z][A-Za-z0-9_]{3,31}`, not a reserved path.
    private static func isName(_ text: Substring) -> Bool {
        guard (4...32).contains(text.count), let first = text.unicodeScalars.first, letters.contains(first),
              all(text, in: nameTail) else { return false }
        return !reserved.contains(text.lowercased())
    }

    private static func isNumber(_ text: Substring) -> Bool {
        text.count <= 19 && all(text, in: digits)
    }

    /// All digits after `+` is a phone number, not an invite.
    private static func invite(_ hash: Substring) -> URL? {
        guard all(hash, in: hashCharacters), !all(hash, in: digits) else { return nil }
        return URL(string: "tg://join?invite=\(hash)")
    }
}
