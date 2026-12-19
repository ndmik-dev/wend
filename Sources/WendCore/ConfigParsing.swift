import Foundation

extension Config {
    /// JSON5 → validated config; every problem found is reported, syntax errors with line and column (SPEC §4.1).
    public static func parse(_ data: Data) throws(ConfigError) -> Config {
        let raw: RawConfig
        do {
            let decoder = JSONDecoder()
            decoder.allowsJSON5 = true
            raw = try decoder.decode(RawConfig.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError([describe(error, data: data)])
        } catch {
            throw ConfigError(["syntax: \(error.localizedDescription)"])
        }
        var problems: [String] = []
        let config = raw.validated(&problems)
        guard problems.isEmpty, let config else { throw ConfigError(problems) }
        return config
    }

    static func describe(_ error: DecodingError, data: Data) -> String {
        let labels = Labels(data)
        switch error {
        case .dataCorrupted(let context) where context.codingPath.isEmpty:
            let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "syntax: \(detail ?? context.debugDescription)"
        case .dataCorrupted(let context) where context.debugDescription == RawKeys.unknown:
            let owner = labels.label(context.codingPath.dropLast())
            let key = "unknown key \"\(context.codingPath.last?.stringValue ?? "")\""
            return owner.isEmpty ? key : "\(owner): \(key)"
        case .dataCorrupted(let context):
            return "\(labels.label(context.codingPath[...])): \(context.debugDescription)"
        case .keyNotFound(let key, let context):
            let owner = labels.label(context.codingPath[...])
            return owner.isEmpty ? "missing key \"\(key.stringValue)\"" : "\(owner): missing key \"\(key.stringValue)\""
        case .typeMismatch(let type, let context), .valueNotFound(let type, let context):
            return "\(labels.label(context.codingPath[...])): expected \(Labels.typeName(type))"
        @unknown default:
            return "\(error)"
        }
    }
}

/// Turns a decoding path into `rules[3] "Acme tools".host`, reading names from the raw file.
private struct Labels {
    private let root: [String: Any]?
    private static let nameKeys = ["rules": "name", "targets": "id", "slackWorkspaces": "domain"]

    init(_ data: Data) {
        root = (try? JSONSerialization.jsonObject(with: data, options: .json5Allowed)) as? [String: Any]
    }

    func label(_ path: ArraySlice<any CodingKey>) -> String {
        var text = ""
        var array: String?
        for key in path {
            if let index = key.intValue {
                text += "[\(index)]"
                if let array, let nameKey = Self.nameKeys[array],
                   let items = root?[array] as? [Any], index < items.count,
                   let name = (items[index] as? [String: Any])?[nameKey] as? String {
                    text += " \"\(name)\""
                }
            } else {
                text += text.isEmpty ? key.stringValue : ".\(key.stringValue)"
                array = path.first?.stringValue == key.stringValue ? key.stringValue : nil
            }
        }
        return text
    }

    static func typeName(_ type: Any.Type) -> String {
        switch type {
        case is String.Type: "a string"
        case is Int.Type: "a number"
        case is Bool.Type: "true or false"
        case is [String].Type: "a list of strings"
        default: "\(type)"
        }
    }
}

// MARK: Raw file

private struct RawKeys: CodingKey {
    static let unknown = "unknown key"
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Decoder {
    /// A typo like `hots` would otherwise make a rule match everything (SPEC §4.1).
    func rejectUnknownKeys<Keys: CodingKey & CaseIterable>(_: Keys.Type) throws {
        let container = try container(keyedBy: RawKeys.self)
        let known = Set(Keys.allCases.map(\.stringValue))
        if let unknown = container.allKeys.first(where: { !known.contains($0.stringValue) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: codingPath + [unknown], debugDescription: RawKeys.unknown))
        }
    }
}

private extension KeyedDecodingContainer {
    /// A condition is one string or a list of strings.
    func stringOrList(_ key: Key) throws -> [String]? {
        guard contains(key) else { return nil }
        if let single = try? decode(String.self, forKey: key) { return [single] }
        return try decode([String].self, forKey: key)
    }
}

private struct RawConfig: Decodable {
    var version: Int
    var fallback: String
    var unmatched: String?
    var clean: RawClean?
    var slackWorkspaces: [RawSlackWorkspace]?
    var targets: [RawTarget]
    var rules: [RawRule]?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, fallback, unmatched, clean, slackWorkspaces, targets, rules
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        fallback = try c.decode(String.self, forKey: .fallback)
        unmatched = try c.decodeIfPresent(String.self, forKey: .unmatched)
        clean = try c.decodeIfPresent(RawClean.self, forKey: .clean)
        slackWorkspaces = try c.decodeIfPresent([RawSlackWorkspace].self, forKey: .slackWorkspaces)
        targets = try c.decode([RawTarget].self, forKey: .targets)
        rules = try c.decodeIfPresent([RawRule].self, forKey: .rules)
    }
}

private struct RawClean: Decodable {
    var tracking: Bool?

    enum CodingKeys: String, CodingKey, CaseIterable { case tracking }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        tracking = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .tracking)
    }
}

private struct RawSlackWorkspace: Decodable {
    var domain: String
    var id: String

    enum CodingKeys: String, CodingKey, CaseIterable { case domain, id }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        domain = try c.decode(String.self, forKey: .domain)
        id = try c.decode(String.self, forKey: .id)
    }
}

private struct RawTarget: Decodable {
    var id: String
    var browser: String?
    var app: String?
    var profile: String?
    var rewrite: String?
    var elseTarget: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, browser, app, profile, rewrite
        case elseTarget = "else"
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        browser = try c.decodeIfPresent(String.self, forKey: .browser)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        profile = try c.decodeIfPresent(String.self, forKey: .profile)
        rewrite = try c.decodeIfPresent(String.self, forKey: .rewrite)
        elseTarget = try c.decodeIfPresent(String.self, forKey: .elseTarget)
    }
}

private struct RawRule: Decodable {
    var name: String
    var host: [String]?
    var path: [String]?
    var query: [String]?
    var from: [String]?
    var sourceConfidence: String?
    var modifiers: [String]?
    var open: String

    enum CodingKeys: String, CodingKey, CaseIterable {
        case name, host, path, query, from, sourceConfidence, modifiers, open
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        host = try c.stringOrList(.host)
        path = try c.stringOrList(.path)
        query = try c.stringOrList(.query)
        from = try c.stringOrList(.from)
        sourceConfidence = try c.decodeIfPresent(String.self, forKey: .sourceConfidence)
        modifiers = try c.stringOrList(.modifiers)
        open = try c.decode(String.self, forKey: .open)
    }
}

// MARK: Validation

private let maxElseSteps = 3

private extension RawConfig {
    func validated(_ problems: inout [String]) -> Config? {
        if version != 1 { problems.append("version: expected 1, found \(version)") }
        let ids = Set(targets.map(\.id))
        let byID = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        if !ids.contains(fallback) {
            problems.append("fallback: \"\(fallback)\" is not a target")
        } else if byID[fallback]?.browser == nil {
            problems.append("fallback: \"\(fallback)\" is not a browser target")
        }
        if let unmatched, unmatched != "ask", !ids.contains(unmatched) {
            problems.append("unmatched: \"\(unmatched)\" is not a target")
        }

        var workspaces: [SlackWorkspace] = []
        for (index, workspace) in (slackWorkspaces ?? []).enumerated() {
            let label = "slackWorkspaces[\(index)] \"\(workspace.domain)\""
            if workspace.domain.isEmpty { problems.append("\(label): domain is empty") }
            if !workspace.id.hasPrefix("T") { problems.append("\(label): id \"\(workspace.id)\" must start with \"T\"") }
            workspaces.append(SlackWorkspace(domain: workspace.domain, id: workspace.id))
        }

        var seen: Set<String> = []
        var built: [Target] = []
        for (index, raw) in targets.enumerated() {
            let label = "targets[\(index)] \"\(raw.id)\""
            if raw.id.isEmpty { problems.append("\(label): id is empty") }
            if raw.id == "ask" { problems.append("\(label): \"ask\" is reserved") }
            if !raw.id.isEmpty, !seen.insert(raw.id).inserted { problems.append("\(label): duplicate id") }

            let kind: Target.Kind?
            switch (raw.browser, raw.app) {
            case (let browser?, nil):
                if raw.rewrite != nil { problems.append("\(label): \"rewrite\" needs \"app\"") }
                if raw.profile != nil, Discovery.chromiumDirectory(for: browser) == nil {
                    problems.append("\(label): \"profile\" works with Chrome and Helium only")
                }
                if let profile = raw.profile, !Target.isDirectoryName(profile) {
                    problems.append("\(label): profile must be a directory name")
                }
                // NSRunningApplication matches bundle identifiers case-sensitively.
                let canonical = Discovery.chromiumDataDirectories.keys.first { $0.caseInsensitiveCompare(browser) == .orderedSame }
                kind = .browser(bundleID: canonical ?? browser, profile: raw.profile)
            case (nil, let app?):
                if raw.profile != nil { problems.append("\(label): \"profile\" needs \"browser\"") }
                var rewrite: Rewrite?
                if let name = raw.rewrite {
                    rewrite = Rewrite(rawValue: name)
                    if rewrite == nil {
                        problems.append("\(label): unknown rewrite \"\(name)\" (\(Rewrite.allCases.map(\.rawValue).joined(separator: ", ")))")
                    }
                }
                kind = .app(bundleID: app, rewrite: rewrite)
            default:
                problems.append("\(label): needs exactly one of \"browser\" or \"app\"")
                kind = nil
            }
            if let bundleID = raw.browser ?? raw.app {
                if bundleID.isEmpty { problems.append("\(label): bundle id is empty") }
                if Wend.isWend(bundleID) { problems.append("\(label): \"\(bundleID)\" is Wend itself") }
            }
            if let next = raw.elseTarget {
                if !ids.contains(next) {
                    problems.append("\(label): else \"\(next)\" is not a target")
                } else if let chainProblem = elseChainProblem(from: raw.id, byID) {
                    problems.append("\(label): \(chainProblem)")
                }
            }
            if let kind { built.append(Target(id: raw.id, kind: kind, elseTarget: raw.elseTarget)) }
        }

        var rulesBuilt: [Rule] = []
        for (index, raw) in (rules ?? []).enumerated() {
            if let rule = raw.validated(label: raw.name.isEmpty ? "rules[\(index)]" : "rules[\(index)] \"\(raw.name)\"",
                                        ids: ids, &problems) {
                rulesBuilt.append(rule)
            }
        }

        return Config(version: version, fallback: fallback, unmatched: unmatched.map(Open.init) ?? .ask,
                      clean: Clean(tracking: clean?.tracking ?? true), slackWorkspaces: workspaces,
                      targets: built, rules: rulesBuilt)
    }

    /// `else` chains end within three steps and never loop (SPEC §1.2).
    func elseChainProblem(from start: String, _ byID: [String: RawTarget]) -> String? {
        var chain = [start]
        var current = start
        while let next = byID[current]?.elseTarget, byID[next] != nil {
            chain.append(next)
            if chain.dropLast().contains(next) { return "else chain loops: \(chain.joined(separator: " → "))" }
            if chain.count - 1 > maxElseSteps { return "else chain longer than \(maxElseSteps): \(chain.joined(separator: " → "))" }
            current = next
        }
        return nil
    }
}

private extension RawRule {
    func validated(label: String, ids: Set<String>, _ problems: inout [String]) -> Rule? {
        let before = problems.count
        if name.isEmpty { problems.append("\(label): name is empty") }
        if host == nil, path == nil, query == nil, from == nil, modifiers == nil {
            problems.append("\(label): no condition; use \"unmatched\" for links no rule takes")
        }
        for (key, list) in [("host", host), ("path", path), ("query", query), ("from", from), ("modifiers", modifiers)] {
            guard let list else { continue }
            if list.isEmpty {
                problems.append("\(label): \"\(key)\" is empty")
            } else if list.contains(where: \.isEmpty) {
                problems.append("\(label): \"\(key)\" has an empty item")
            }
        }
        for pattern in host ?? [] where !pattern.isEmpty && !HostPattern.isValid(pattern) {
            problems.append("\(label): \"\(pattern)\" is not a host or *.host pattern")
        }
        for pattern in path ?? [] where !pattern.isEmpty && !pattern.hasPrefix("/") {
            problems.append("\(label): path \"\(pattern)\" must start with \"/\"")
        }
        var confidence = SourceConfidence.high
        if let sourceConfidence {
            if let value = SourceConfidence(rawValue: sourceConfidence) {
                confidence = value
            } else {
                problems.append("\(label): unknown sourceConfidence \"\(sourceConfidence)\" (\(SourceConfidence.allCases.map(\.rawValue).joined(separator: ", ")))")
            }
        }
        var keys: [Modifier]?
        if let modifiers {
            keys = []
            for name in modifiers where !name.isEmpty {
                if let key = Modifier(rawValue: name) {
                    keys?.append(key)
                } else if name == "option" {
                    problems.append("\(label): \"option\" is reserved: held, it always opens the picker")
                } else {
                    problems.append("\(label): unknown modifier \"\(name)\" (\(Modifier.allCases.map(\.rawValue).joined(separator: ", ")))")
                }
            }
        }
        if open != "ask", !ids.contains(open) { problems.append("\(label): open \"\(open)\" is not a target") }
        guard problems.count == before else { return nil }
        return Rule(name: name, host: host, path: path, query: query, from: from, sourceConfidence: confidence,
                    modifiers: keys, open: Open(open))
    }
}

extension Target {
    static func isDirectoryName(_ name: String) -> Bool {
        !(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == "." || name == ".."
          || name.contains("/") || name.contains("\0"))
    }
}

enum HostPattern {
    /// `host` or `*.host`; no other wildcard, no scheme, port, path or userinfo.
    static func isValid(_ pattern: String) -> Bool {
        if pattern.hasPrefix("[") { return Link.normalise(host: pattern) != nil }
        let body = pattern.hasPrefix("*.") ? String(pattern.dropFirst(2)) : pattern
        guard !body.isEmpty, !body.hasPrefix("."), !body.hasSuffix(".."), !body.contains("..") else { return false }
        let forbidden = CharacterSet(charactersIn: "*/:@?#[]\\%").union(.whitespacesAndNewlines).union(.controlCharacters)
        return body.unicodeScalars.allSatisfy { !forbidden.contains($0) } && Link.normalise(host: body) != nil
    }
}
