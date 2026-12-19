import Foundation

/// Why a rule never decides a link: an earlier rule matches every link it matches, and the first match wins (SPEC §4.2).
public enum Shadow: Sendable, Equatable {
    /// A rule of the manual `wend.json5`; manual rules run first.
    case manual(index: Int, name: String)
    /// An earlier app-managed rule.
    case rule(Int)
}

/// For each app-managed rule, the first rule before it that matches every link it matches, or `nil`.
/// Manual rules run before all of them. Only provable cover counts, so a warning is never wrong; a rule
/// the check cannot prove covered gets none.
public func shadows(manual: [Rule], rules: [Rule]) -> [Shadow?] {
    rules.indices.map { index in
        if let first = manual.firstIndex(where: { $0.covers(rules[index]) }) {
            return .manual(index: first, name: manual[first].name)
        }
        return rules[..<index].firstIndex { $0.covers(rules[index]) }.map(Shadow.rule)
    }
}

extension Rule {
    /// True when every link and context `other` matches, this rule matches too. Conservative: false
    /// whenever that cannot be shown from the conditions alone.
    public func covers(_ other: Rule) -> Bool {
        Self.all(host, other.host, HostMatcher.covers)
            && Self.all(path, other.path, Glob.covers)
            && Self.all(query, other.query, Self.queryCovers)
            && Self.all(modifiers, other.modifiers, ==)
            && sourceCovers(other)
    }

    /// No condition covers anything; a condition covers another when each of the other's elements is covered
    /// by one of its own (both are OR lists).
    private static func all<T>(_ mine: [T]?, _ theirs: [T]?, _ covers: (T, T) -> Bool) -> Bool {
        guard let mine else { return true }
        guard let theirs, !theirs.isEmpty else { return false }
        return theirs.allSatisfy { item in mine.contains { covers($0, item) } }
    }

    private static func queryCovers(_ wanted: String, _ other: String) -> Bool {
        if wanted == other { return true }
        return !wanted.contains("=") && other.hasPrefix(wanted + "=")
    }

    private func sourceCovers(_ other: Rule) -> Bool {
        guard let from else { return true }
        // A low-confidence source matches `other` but not this rule.
        if sourceConfidence == .high, other.sourceConfidence == .any { return false }
        return Self.all(from, other.from) { $0.caseInsensitiveCompare($1) == .orderedSame }
    }
}

extension HostMatcher {
    static func covers(_ pattern: String, _ other: String) -> Bool {
        let wildcard = other.hasPrefix("*.")
        guard let host = Link.normalise(host: wildcard ? String(other.dropFirst(2)) : other) else { return false }
        if pattern.hasPrefix("*.") { return matches(host, pattern: pattern) }
        return !wildcard && matches(host, pattern: pattern)
    }
}

extension Glob {
    /// Every path `other` matches, `pattern` matches. Proven for the shapes rules use: equal patterns, and a
    /// literal prefix ending in `/**` against anything whose literal part sits inside that folder.
    static func covers(_ pattern: String, _ other: String) -> Bool {
        if pattern == other || pattern == "**" { return true }
        guard pattern.hasSuffix("/**") else { return !other.contains("*") && matches(other, pattern: pattern) }
        let folder = String(pattern.dropLast(3))
        guard !folder.contains("*") else { return false }
        let literal = other.prefix { $0 != "*" }
        if literal.count == other.count { return other == folder || other.hasPrefix(folder + "/") }
        return literal.hasPrefix(folder + "/")
    }
}

public struct RuleInputError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String
}

/// What the owner types into the rule editor, checked and normalised before it becomes a `UIRule`.
/// Only explicit conditions are kept, never a pasted URL (SPEC §7.3).
public enum RuleInput {
    /// A plain host: `GitHub.com.` → `github.com`, IDNA to ASCII. Not a URL, a pattern, or a host with port or user.
    public static func host(_ text: String) throws(RuleInputError) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("*"), !trimmed.hasPrefix("["), let host = Link.normalise(host: trimmed) else {
            throw RuleInputError(description: "Enter a host like github.com, without https:// or a path.")
        }
        return host
    }

    /// A folder: `/acme/` → `/acme`, percent-encoded like the paths it is matched against; empty or `/` → `nil`.
    /// No query, fragment, wildcard or dot segment.
    public static func folder(_ text: String) throws(RuleInputError) -> String? {
        var folder = text.trimmingCharacters(in: .whitespaces)
        while folder.hasSuffix("/") { folder.removeLast() }
        if folder.isEmpty { return nil }
        let invalid = RuleInputError(description: "Enter a folder starting with /, without ? or #.")
        guard folder.hasPrefix("/"), !folder.contains(where: { "?#*\\".contains($0) }) else { throw invalid }
        var encoded = ""
        let bytes = Array(folder.utf8)
        let allowed = CharacterSet.urlPathAllowed
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "%") {
                guard index + 2 < bytes.count, bytes[index + 1].isHexDigit, bytes[index + 2].isHexDigit else { throw invalid }
                encoded += String(decoding: bytes[index...index + 2], as: UTF8.self).uppercased()
                index += 3
                continue
            }
            if byte < 0x80, allowed.contains(Unicode.Scalar(byte)) {
                encoded.append(Character(Unicode.Scalar(byte)))
            } else {
                encoded += String(format: "%%%02X", byte)
            }
            index += 1
        }
        let segments = encoded.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.contains(where: { segment in
            let decoded = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
            return segment.isEmpty || decoded == "." || decoded == ".."
        }) else { throw invalid }
        return encoded
    }
}

private extension UInt8 {
    var isHexDigit: Bool { (48...57).contains(self) || (65...70).contains(self) || (97...102).contains(self) }
}

/// What the Settings tester shows for a link: the real `decide` against the merged config, nothing handed off
/// and nothing stored.
public struct LinkTestAnswer: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case target(String)
        case picker
        case notALink
    }

    public var outcome: Outcome
    public var detail: String

    public init(outcome: Outcome, detail: String) {
        self.outcome = outcome
        self.detail = detail
    }

    /// `source`: a bundle id taken as a direct, high-confidence sender; `nil` for an unknown one. `manualCount`:
    /// how many of `config.rules` come from the manual file, which run first.
    public init(text: String, source: String?, config: Config, environment: RoutingEnvironment, manualCount: Int) {
        let context = LinkContext(source: source.map { Source(bundleID: $0, confidence: .high) })
        switch decide(text, context, config, environment) {
        case .drop:
            self.init(outcome: .notALink, detail: "Enter an HTTP or HTTPS link.")
        case .ask(let pending):
            if case .invalid(let reason) = pending.reason {
                self.init(outcome: .notALink, detail: "Not a valid link: \(reason). The picker would only offer Copy.")
            } else {
                self.init(outcome: .picker, detail: Self.why(pending.evaluation, config, manualCount))
            }
        case .handoff(_, let target, let evaluation):
            self.init(outcome: .target(target), detail: Self.why(evaluation, config, manualCount))
        }
    }

    private static func why(_ evaluation: Evaluation?, _ config: Config, _ manualCount: Int) -> String {
        guard let evaluation, let index = evaluation.decidingRule else {
            switch config.unmatched {
            case .ask: return "No matching rule · Ask each time"
            case .target(config.fallback): return "No matching rule · Use fallback"
            case .target(let id): return "No matching rule · Opens in \(Target.displayName(id))"
            }
        }
        let name = config.rules[index].name
        return index < manualCount ? "wend.json5 · \(name)" : "Rule \(index - manualCount + 1) · \(name)"
    }
}
