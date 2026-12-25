import Foundation

/// Where a link came from (SPEC §3.2).
public struct Source: Sendable, Equatable {
    public enum Confidence: Sendable, Equatable {
        case high, low
    }

    public var bundleID: String
    public var confidence: Confidence

    public init(bundleID: String, confidence: Confidence) {
        self.bundleID = bundleID
        self.confidence = confidence
    }
}

/// What is known about a click besides the URL.
public struct LinkContext: Sendable, Equatable {
    public var source: Source?
    public var modifiers: Set<Modifier>
    /// Option is reserved: held, it always opens the picker (SPEC §3.3).
    public var option: Bool

    public init(source: Source? = nil, modifiers: Set<Modifier> = [], option: Bool = false) {
        self.source = source
        self.modifiers = modifiers
        self.option = option
    }
}

/// The result of running every rule against a link (SPEC §4.2).
public struct Evaluation: Sendable, Equatable {
    public struct Report: Sendable, Equatable {
        public var index: Int
        public var name: String
        public var misses: [String]
        public var matched: Bool { misses.isEmpty }
    }

    public var decision: Open
    /// The first matching rule, unless Option forced the picker or no rule matched.
    public var decidingRule: Int?
    /// Every matching rule in config order; seeds the picker order (SPEC §7.1).
    public var matches: [Int]
    public var reports: [Report]
    public var optionHeld: Bool
}

public func evaluate(_ link: Link, _ context: LinkContext, _ config: Config) -> Evaluation {
    let reports = config.rules.enumerated().map { index, rule in
        Evaluation.Report(index: index, name: rule.name, misses: rule.misses(link, context))
    }
    let matches = reports.filter(\.matched).map(\.index)
    if context.option {
        return Evaluation(decision: .ask, decidingRule: nil, matches: matches, reports: reports, optionHeld: true)
    }
    if let first = matches.first {
        return Evaluation(decision: config.rules[first].open, decidingRule: first, matches: matches, reports: reports, optionHeld: false)
    }
    return Evaluation(decision: config.unmatched, decidingRule: nil, matches: [], reports: reports, optionHeld: false)
}

extension Rule {
    public func matches(_ link: Link, _ context: LinkContext) -> Bool {
        misses(link, context).isEmpty
    }

    /// Why each named condition failed; empty when the rule matches. A condition is a list: any element (OR);
    /// the rule needs every condition it names (AND).
    public func misses(_ link: Link, _ context: LinkContext) -> [String] {
        var misses: [String] = []
        if let host, !host.contains(where: { HostMatcher.matches(link.host, pattern: $0) }) {
            misses.append("host \(link.host) is not \(host.joined(separator: " or "))")
        }
        let path = link.path.isEmpty ? "/" : link.path
        if let patterns = self.path, !patterns.contains(where: { Glob.matches(path, pattern: $0) }) {
            misses.append("path \(path) is not \(patterns.joined(separator: " or "))")
        }
        if let query, !query.contains(where: { Self.queryHas(link.query, $0) }) {
            misses.append("query has no \(query.joined(separator: " or "))")
        }
        if let from {
            if let source = context.source {
                if source.confidence == .low, sourceConfidence == .high {
                    misses.append("source \(source.bundleID) has low confidence; the rule needs sourceConfidence: \"any\"")
                } else if !from.contains(where: { $0.caseInsensitiveCompare(source.bundleID) == .orderedSame }) {
                    misses.append("source \(source.bundleID) is not \(from.joined(separator: " or "))")
                }
            } else {
                misses.append("source unknown")
            }
        }
        if let modifiers, !modifiers.contains(where: context.modifiers.contains) {
            misses.append("none of \(modifiers.map(\.rawValue).joined(separator: ", ")) held")
        }
        return misses
    }

    /// `key` is present as `key` or `key=…`; `key=value` is present exactly; both on percent-encoded items.
    private static func queryHas(_ query: String?, _ wanted: String) -> Bool {
        guard let query else { return false }
        return query.split(separator: "&").contains { item in
            wanted.contains("=") ? item == wanted : item.prefix { $0 != "=" } == wanted
        }
    }
}

enum HostMatcher {
    /// `example.com` exactly, or `*.example.com`: the domain itself and any subdomain on a label boundary.
    static func matches(_ host: String, pattern: String) -> Bool {
        if pattern.hasPrefix("*.") {
            guard let base = Link.normalise(host: String(pattern.dropFirst(2))) else { return false }
            return host == base || host.hasSuffix("." + base)
        }
        return Link.normalise(host: pattern) == host
    }
}

enum Glob {
    /// `*` within one segment, `**` across segments; `/x/**` also matches `/x` itself. Everything else is literal.
    /// `path` is a `Link.path`; the pattern is brought to the same form here, so rules keep what the owner wrote.
    static func matches(_ path: String, pattern: String) -> Bool {
        let pattern = Link.canonicalPath(pattern)
        if pattern.hasSuffix("/**"), path == String(pattern.dropLast(3)) { return true }
        enum Token { case byte(UInt8), star, doubleStar }
        var tokens: [Token] = []
        let bytes = Array(pattern.utf8)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "*") {
                if i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "*") {
                    tokens.append(.doubleStar)
                    i += 2
                } else {
                    tokens.append(.star)
                    i += 1
                }
            } else {
                tokens.append(.byte(bytes[i]))
                i += 1
            }
        }
        let text = Array(path.utf8)
        // reachable[j]: the tokens so far can consume exactly text[0..<j].
        var reachable = [Bool](repeating: false, count: text.count + 1)
        reachable[0] = true
        for token in tokens {
            var next = [Bool](repeating: false, count: text.count + 1)
            switch token {
            case .byte(let byte):
                for j in 0..<text.count where reachable[j] && text[j] == byte { next[j + 1] = true }
            case .star, .doubleStar:
                var open = false
                for j in 0...text.count {
                    if reachable[j] { open = true }
                    next[j] = open
                    if j < text.count, case .star = token, text[j] == UInt8(ascii: "/") { open = false }
                }
            }
            reachable = next
        }
        return reachable[text.count]
    }
}
