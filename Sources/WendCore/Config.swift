import Foundation

/// The config file, SPEC §4.1.
public struct Config: Sendable, Equatable {
    private(set) var hasSyntheticDefault = false
    public var version: Int
    public var fallback: String
    public var unmatched: Open
    public var clean: Clean
    public var slackWorkspaces: [SlackWorkspace]
    public var targets: [Target]
    public var rules: [Rule]
    /// The app-managed settings merged into this config; empty for a manual file alone.
    public var uiSettings: UISettings

    public init(version: Int = 1, fallback: String, unmatched: Open = .ask, clean: Clean = Clean(),
                slackWorkspaces: [SlackWorkspace] = [], targets: [Target], rules: [Rule] = [], uiSettings: UISettings = UISettings()) {
        self.version = version
        self.fallback = fallback
        self.unmatched = unmatched
        self.clean = clean
        self.slackWorkspaces = slackWorkspaces
        self.targets = targets
        self.rules = rules
        self.uiSettings = uiSettings
    }

    public func target(_ id: String) -> Target? { targets.first { $0.id == id } }
    public var fallbackTarget: Target? { target(fallback) }

    /// Behaviour with no usable file: ask for every link, fall back to the previous default browser (SPEC §4.1).
    public static func withoutFile(previousBrowser: String?) -> Config {
        var browser = "com.apple.Safari"
        if let previousBrowser, !previousBrowser.isEmpty, !Wend.isWend(previousBrowser) { browser = previousBrowser }
        var config = Config(fallback: "default", targets: [Target(id: "default", kind: .browser(bundleID: browser, profile: nil))])
        config.hasSyntheticDefault = true
        return config
    }
}

public enum Open: Sendable, Equatable {
    case ask
    case target(String)

    init(_ text: String) { self = text == "ask" ? .ask : .target(text) }
}

public struct Clean: Sendable, Equatable {
    public var tracking: Bool

    public init(tracking: Bool = true) {
        self.tracking = tracking
    }
}

public struct SlackWorkspace: Sendable, Equatable {
    public var domain: String
    public var id: String

    public init(domain: String, id: String) {
        self.domain = domain
        self.id = id
    }
}

public struct Target: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case browser(bundleID: String, profile: String?)
        case app(bundleID: String, rewrite: Rewrite?)
    }

    public var id: String
    public var kind: Kind
    public var elseTarget: String?

    public init(id: String, kind: Kind, elseTarget: String? = nil) {
        self.id = id
        self.kind = kind
        self.elseTarget = elseTarget
    }

    public var bundleID: String {
        switch kind {
        case .browser(let bundleID, _), .app(let bundleID, _): bundleID
        }
    }
}

public enum Rewrite: String, Sendable, CaseIterable {
    case slack, telegram
}

public struct Rule: Sendable, Equatable {
    public var name: String
    public var host: [String]?
    public var path: [String]?
    public var query: [String]?
    public var from: [String]?
    public var sourceConfidence: SourceConfidence
    public var modifiers: [Modifier]?
    public var open: Open

    public init(name: String, host: [String]? = nil, path: [String]? = nil, query: [String]? = nil, from: [String]? = nil,
                sourceConfidence: SourceConfidence = .high, modifiers: [Modifier]? = nil, open: Open) {
        self.name = name
        self.host = host
        self.path = path
        self.query = query
        self.from = from
        self.sourceConfidence = sourceConfidence
        self.modifiers = modifiers
        self.open = open
    }
}

public enum SourceConfidence: String, Sendable, CaseIterable {
    case high, any
}

/// Option is not here: it is reserved for the picker (SPEC §3.3).
public enum Modifier: String, Sendable, CaseIterable {
    case shift, command, control
}

public struct ConfigError: Error, Sendable, Equatable, CustomStringConvertible {
    public var messages: [String]

    public init(_ messages: [String]) {
        self.messages = messages
    }

    public var description: String { messages.joined(separator: "\n") }

    /// Where each problem is, without the quoted values: a message can quote a pasted URL (hard rule 4).
    public var logLine: String {
        let places = messages.map { message in message.range(of: ": ").map { String(message[..<$0.lowerBound]) } ?? "config" }
        return "config error: " + places.joined(separator: "; ")
    }
}

extension Config {
    /// A browser the owner picked from discovery, as a plain target with an id no config target uses.
    public func addingPickedBrowser(_ bundleID: String) -> (config: Config, id: String) {
        let id = pickedBrowserID(bundleID)
        var config = self
        config.targets.append(Target(id: id, kind: .browser(bundleID: bundleID, profile: nil)))
        return (config, id)
    }

    func pickedBrowserID(_ bundleID: String) -> String {
        var id = "picked \(bundleID)"
        while target(id) != nil { id += "'" }
        return id
    }
}

extension Wend {
    public static func isWend(_ bundleID: String) -> Bool {
        bundleID.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
    }
}
