import Foundation

extension Config {
    public func recentTargetID(_ id: String) -> String {
        guard hasSyntheticDefault, id == "default", let browser = target(id) else { return id }
        return pickedBrowserID(browser.bundleID)
    }
}

/// The menu's Recent list (SPEC §7.2): host and target name only, newest first, in memory only (hard rule 4).
public struct RecentLinks: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var host: String
        public var target: String
        public var targetID: String? = nil
    }

    public static let limit = 5
    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func record(_ link: Link, target: String, targetID: String? = nil) {
        entries.insert(Entry(host: link.host, target: target, targetID: targetID), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }
}

/// "Ask every time" for 15 minutes or an hour (SPEC §7.2): every link goes to the picker until it ends.
public struct AskEveryTime: Sendable, Equatable {
    private var until: Date?
    /// The chosen duration while it runs, for the submenu's checkmark.
    public private(set) var minutes: Int?

    public init() {}

    public mutating func start(minutes: Int, at now: Date) {
        self.minutes = minutes
        until = now.addingTimeInterval(TimeInterval(minutes * 60))
    }

    public mutating func stop() {
        until = nil
        minutes = nil
    }

    public func isActive(at now: Date) -> Bool {
        guard let until else { return false }
        return now < until
    }

    /// Rounded up, so the last seconds still read "1 min".
    public func minutesLeft(at now: Date) -> Int? {
        guard let until, now < until else { return nil }
        return Int((until.timeIntervalSince(now) / 60).rounded(.up))
    }
}

extension Route {
    /// While "Ask every time" runs, a link a rule would hand off goes to the picker instead, rule's pick first.
    public func askingEveryTime(_ context: LinkContext) -> Route {
        guard case .handoff(let link, _, let evaluation) = self else { return self }
        return .ask(PendingLink(text: link.text, link: link, evaluation: evaluation, context: context, reason: .askEveryTime))
    }
}

extension Target {
    /// `northwind-grid` → `Northwind Grid`: how a target id reads in the picker, the menu and notices.
    public static func displayName(_ id: String) -> String {
        id.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
