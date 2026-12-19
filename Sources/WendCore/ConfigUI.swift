import Foundation

extension UISettings {
    public static let fileName = "rules.ui.json5"

    /// JSON5 → settings; checks shape only. `Config.merging(_:)` checks them against the targets.
    public static func parse(_ data: Data) throws(ConfigError) -> UISettings {
        let raw: RawUISettings
        do {
            let decoder = JSONDecoder()
            decoder.allowsJSON5 = true
            raw = try decoder.decode(RawUISettings.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError(["\(fileName) \(Config.describe(error, data: data))"])
        } catch {
            throw ConfigError(["\(fileName) syntax: \(error.localizedDescription)"])
        }
        if raw.version != 1 { throw ConfigError(["\(fileName) version: expected 1, found \(raw.version)"]) }
        return UISettings(
            profiles: (raw.profiles ?? []).map {
                UIProfile(id: $0.id, name: $0.name, bundleID: $0.bundleID, directory: $0.directory, color: $0.color, visible: $0.visible ?? true)
            },
            rules: (raw.rules ?? []).map { UIRule(host: $0.host, target: $0.target, folder: $0.folder, source: $0.source) },
            fallback: raw.fallback, ask: raw.ask, tracking: raw.tracking)
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return ((try? encoder.encode(FileUISettings(self))) ?? Data()) + Data("\n".utf8)
    }
}

extension Config {
    /// The manual config with the app-managed settings on top: manual rules first, then the settings' rules.
    public func merging(_ ui: UISettings) throws(ConfigError) -> Config {
        let file = UISettings.fileName
        var problems: [String] = []
        var merged = self

        var seen: Set<String> = []
        for (index, profile) in ui.profiles.enumerated() {
            let label = "\(file) profiles[\(index)]"
            if profile.id.isEmpty { problems.append("\(label): id is empty"); continue }
            if profile.id == "ask" { problems.append("\(label): \"ask\" is reserved"); continue }
            if !seen.insert(profile.id).inserted { problems.append("\(label): duplicate id"); continue }
            if let color = profile.color, !(0...0xFFFF_FFFF).contains(color) {
                problems.append("\(label): color must be ARGB from 0 to 0xFFFFFFFF")
            }
            // A manual target keeps its definition; the profile only changes how it is shown.
            if target(profile.id) != nil { continue }
            let canonical = Discovery.chromiumDataDirectories.keys.first { $0.caseInsensitiveCompare(profile.bundleID) == .orderedSame }
            let bundleID = canonical ?? profile.bundleID
            if Wend.isWend(bundleID) { problems.append("\(label): \"\(bundleID)\" is Wend itself") }
            if let directory = profile.directory {
                if canonical == nil {
                    problems.append("\(label): \"directory\" works with Chrome and Helium only")
                } else if !Target.isDirectoryName(directory) {
                    problems.append("\(label): directory must be a directory name")
                }
            }
            if bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("\(label): bundle id is empty") }
            merged.targets.append(Target(id: profile.id, kind: .browser(bundleID: bundleID, profile: profile.directory)))
        }

        let ids = Set(merged.targets.map(\.id))
        for (index, rule) in ui.rules.enumerated() {
            let label = "\(file) rules[\(index)]"
            if !HostPattern.isValid(rule.host) { problems.append("\(label): \"\(rule.host)\" is not a host or *.host pattern") }
            if rule.target != "ask", !ids.contains(rule.target) { problems.append("\(label): target \"\(rule.target)\" is not a target") }
            if let folder = rule.folder {
                if !folder.hasPrefix("/") {
                    problems.append("\(label): folder \"\(folder)\" must start with \"/\"")
                } else if !Self.isPlainFolder(folder) {
                    problems.append("\(label): folder \"\(folder)\" must be a plain percent-encoded path")
                }
            }
            if let source = rule.source, source.isEmpty || source.unicodeScalars.contains(where: Self.notInBundleID) {
                problems.append("\(label): source is not a bundle id")
            }
        }

        // With no manual file, setup can give the previous browser a stable profile ID.
        if hasSyntheticDefault, ui.fallback == nil, let previous = fallbackTarget,
           let profile = merged.targets.first(where: { $0.id != previous.id && $0.kind == previous.kind }) {
            merged.fallback = profile.id
        }
        if let fallback = ui.fallback {
            if merged.target(fallback) == nil {
                problems.append("\(file) fallback: \"\(fallback)\" is not a target")
            } else if case .app = merged.target(fallback)?.kind {
                problems.append("\(file) fallback: \"\(fallback)\" is not a browser target")
            } else {
                merged.fallback = fallback
            }
        }
        guard problems.isEmpty else { throw ConfigError(problems) }

        if let ask = ui.ask {
            merged.unmatched = ask ? .ask : .target(merged.fallback)
        } else if unmatched == .target(fallback) {
            // Unmatched links followed the fallback, so they follow the one chosen in Settings.
            merged.unmatched = .target(merged.fallback)
        }
        if let tracking = ui.tracking { merged.clean.tracking = tracking }
        merged.rules += ui.rules.map(\.rule)
        merged.uiSettings = ui
        return merged
    }

    private static func notInBundleID(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
    }

    /// Literal, percent-encoded segments only: the matcher compares the encoded path, `*` is a glob,
    /// and dot segments are resolved before matching, so none of them could match as written.
    static func isPlainFolder(_ folder: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~!$&'()+,;=:@%".utf8)
        let hex = Set("0123456789abcdefABCDEF".utf8)
        var trimmed = Substring(folder)
        while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        guard !trimmed.isEmpty else { return true }
        for segment in trimmed.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            let bytes = Array(segment.utf8)
            guard !bytes.isEmpty, bytes.allSatisfy(allowed.contains) else { return false }
            for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "%") {
                guard index + 2 < bytes.count, hex.contains(bytes[index + 1]), hex.contains(bytes[index + 2]) else { return false }
            }
            let decoded = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
            if decoded == "." || decoded == ".." { return false }
        }
        return true
    }
}

// MARK: File

private struct RawUISettings: Decodable {
    var version: Int
    var profiles: [RawUIProfile]?
    var rules: [RawUIRule]?
    var fallback: String?
    var ask: Bool?
    var tracking: Bool?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, profiles, rules, fallback, ask, tracking
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        profiles = try c.decodeIfPresent([RawUIProfile].self, forKey: .profiles)
        rules = try c.decodeIfPresent([RawUIRule].self, forKey: .rules)
        fallback = try c.decodeIfPresent(String.self, forKey: .fallback)
        ask = try c.decodeIfPresent(Bool.self, forKey: .ask)
        tracking = try c.decodeIfPresent(Bool.self, forKey: .tracking)
    }
}

private struct RawUIProfile: Decodable {
    var id: String
    var name: String
    var bundleID: String
    var directory: String?
    var color: Int?
    var visible: Bool?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, bundleID, directory, color, visible
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        directory = try c.decodeIfPresent(String.self, forKey: .directory)
        color = try c.decodeIfPresent(Int.self, forKey: .color)
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible)
    }
}

private struct RawUIRule: Decodable {
    var host: String
    var target: String
    var folder: String?
    var source: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case host, target, folder, source
    }

    init(from decoder: any Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        target = try c.decode(String.self, forKey: .target)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

private struct FileUISettings: Encodable {
    struct Profile: Encodable {
        var id: String, name: String, bundleID: String
        var directory: String?, color: Int?
        var visible: Bool
    }
    struct Rule: Encodable {
        var host: String, target: String
        var folder: String?, source: String?
    }

    var version = 1
    var profiles: [Profile]
    var rules: [Rule]
    var fallback: String?
    var ask: Bool?
    var tracking: Bool?

    init(_ settings: UISettings) {
        profiles = settings.profiles.map {
            Profile(id: $0.id, name: $0.name, bundleID: $0.bundleID, directory: $0.directory, color: $0.color, visible: $0.visible)
        }
        rules = settings.rules.map { Rule(host: $0.host, target: $0.target, folder: $0.folder, source: $0.source) }
        fallback = settings.fallback
        ask = settings.ask
        tracking = settings.tracking
    }
}
