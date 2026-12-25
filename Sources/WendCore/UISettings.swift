import Foundation

/// What the Settings window and the picker manage, stored in `rules.ui.json5` next to `wend.json5` (SPEC hard rule 6).
/// Manual rules come first; set values here override the manual file's fallback, unmatched and tracking.
public struct UISettings: Sendable, Equatable {
    public var profiles: [UIProfile]
    public var rules: [UIRule]
    /// A config reload may have replaced this profile while the editor was open.
    public mutating func updateProfile(_ original: UIProfile, name: String, color: Int?) -> Bool {
        guard let index = profiles.firstIndex(of: original) else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profiles[index].name = trimmed.isEmpty || name == original.name ? original.name : trimmed
        profiles[index].color = color
        return true
    }

    /// A target id; must be a browser target.
    public var fallback: String?
    /// `true`: unmatched links open the picker; `false`: they open in the fallback.
    public var ask: Bool?
    public var tracking: Bool?

    public init(profiles: [UIProfile] = [], rules: [UIRule] = [], fallback: String? = nil, ask: Bool? = nil, tracking: Bool? = nil) {
        self.profiles = profiles
        self.rules = rules
        self.fallback = fallback
        self.ask = ask
        self.tracking = tracking
    }
}

/// A browser or profile as the owner sees it. An id equal to a manual target only changes how that target is shown;
/// any other id adds a browser target.
public struct UIProfile: Sendable, Equatable {
    public var id: String
    public var name: String
    public var bundleID: String
    /// Chromium profile directory, such as `Profile 2`.
    public var directory: String?
    /// ARGB.
    public var color: Int?
    public var visible: Bool

    public init(id: String, name: String, bundleID: String, directory: String? = nil, color: Int? = nil, visible: Bool = true) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.directory = directory
        self.color = color
        self.visible = visible
    }
}

public struct UIRule: Sendable, Equatable {
    public var host: String
    public var target: String
    /// A path prefix matched on segment boundaries: `/acme` matches `/acme` and `/acme/x`, not `/acmex`.
    public var folder: String?
    /// A source app bundle id.
    public var source: String?

    public init(host: String, target: String, folder: String? = nil, source: String? = nil) {
        self.host = host
        self.target = target
        self.folder = folder
        self.source = source
    }

    public var rule: Rule {
        let prefix = folder.map { String($0.reversed().drop { $0 == "/" }.reversed()) }
        let path = prefix.flatMap { $0.isEmpty ? nil : [$0 + "/**"] }
        var name = host + (path == nil ? "" : prefix ?? "")
        if let source { name += " from \(source)" }
        return Rule(name: name, host: [host], path: path, from: source.map { [$0] }, open: Open(target))
    }
}

extension UISettings {
    /// These settings with a rule made in the picker. It replaces a rule with the same conditions and goes first,
    /// except that a rule for a whole host stays below that host's folder and source rules. `isTarget`: the config
    /// already has a target with the profile's id. `nil` when that id now stands for another browser.
    public func remembering(_ rule: UIRule, profile: UIProfile, isTarget: Bool) -> UISettings? {
        var value = self
        if let found = profiles.first(where: { $0.id == profile.id }) {
            guard found.bundleID == profile.bundleID, found.directory == profile.directory else { return nil }
        } else if !isTarget {
            value.profiles.append(profile)
        }
        value.rules.removeAll { $0.host == rule.host && $0.folder == rule.folder && $0.source == rule.source }
        var index = 0
        if rule.folder == nil, rule.source == nil,
           let last = value.rules.lastIndex(where: { $0.host == rule.host && ($0.folder != nil || $0.source != nil) }) {
            index = last + 1
        }
        value.rules.insert(rule, at: index)
        return value
    }
}
