/// One process as the source walk needs it.
public struct ProcessEntry: Sendable, Equatable {
    public var pid: Int32
    public var parent: Int32?
    public var name: String
    public var bundleID: String?

    public init(pid: Int32, parent: Int32?, name: String, bundleID: String?) {
        self.pid = pid
        self.parent = parent
        self.name = name
        self.bundleID = bundleID
    }
}

/// The running processes; `nil` when the process has exited or cannot be read.
public protocol ProcessTable: Sendable {
    func process(_ pid: Int32) -> ProcessEntry?
}

private let relays: Set<String> = ["lsboxd", "lsd", "launchd", "NotificationCenter", "usernoted"]
private let maxLevels = 8

/// SPEC §3.2: the sender's app, walking up from helpers; otherwise the last app that was active before Wend,
/// with low confidence; otherwise unknown.
public func resolveSource(senderPID: Int32?, _ table: any ProcessTable, lastActiveApp: String?) -> Source? {
    let fallback = lastActiveApp.flatMap { Wend.isWend($0) ? nil : Source(bundleID: $0, confidence: .low) }
    guard var pid = senderPID, pid > 1 else { return fallback }
    var visited: Set<Int32> = []
    for _ in 0..<maxLevels {
        guard visited.insert(pid).inserted, let entry = table.process(pid), !relays.contains(entry.name) else { return fallback }
        if let bundleID = entry.bundleID, !bundleID.isEmpty {
            return Wend.isWend(bundleID) ? fallback : Source(bundleID: bundleID, confidence: .high)
        }
        guard let parent = entry.parent, parent > 1 else { return fallback }
        pid = parent
    }
    return fallback
}

/// The last app other than Wend to become active. LaunchServices activates Wend with each link, so the
/// frontmost app at arrival is always Wend (SPEC §3.2).
public struct ActiveAppTracker: Sendable {
    public private(set) var lastActive: String?

    public init() {}

    public mutating func activated(_ bundleID: String?) {
        guard let bundleID, !Wend.isWend(bundleID) else { return }
        lastActive = bundleID
    }
}
