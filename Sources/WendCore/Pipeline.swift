import Foundation

/// What routing needs besides the config: Slack team ids and the Chromium profiles discovery could read.
public struct RoutingEnvironment: Sendable, Equatable {
    /// Workspace domain (lowercased) → team id.
    public var slackTeams: [String: String]
    /// Browser bundle id → profile directories, only for browsers whose `Local State` was read.
    public var profiles: [String: [String]]

    public init(slackTeams: [String: String], profiles: [String: [String]]) {
        self.slackTeams = slackTeams
        self.profiles = profiles
    }

    /// Discovered workspaces, overridden by the config's `slackWorkspaces` (SPEC §6.2).
    public init(config: Config, discovery: DiscoveryReport) {
        var teams: [String: String] = [:]
        for workspace in discovery.slackWorkspaces + config.slackWorkspaces { teams[workspace.domain.lowercased()] = workspace.id }
        var profiles: [String: [String]] = [:]
        for browser in discovery.browsers where !browser.profiles.isEmpty {
            profiles[browser.bundleID] = browser.profiles.map(\.directory)
        }
        self.init(slackTeams: teams, profiles: profiles)
    }
}

// MARK: Deciding (SPEC §2)

public enum PickerReason: Sendable, Equatable {
    case rule(String)
    case unmatched
    case option
    /// An http(s) link that failed §3.1: shown with Copy only, never handed off.
    case invalid(LinkRejection)
    /// Every handoff of the chain failed (SPEC §1.1).
    case handoffFailed
}

/// A link waiting for the owner's choice.
public struct PendingLink: Sendable, Equatable {
    /// The cleaned link, or the text as received when it did not pass validation.
    public var text: String
    public var link: Link?
    public var evaluation: Evaluation?
    public var context: LinkContext
    public var reason: PickerReason

    public init(text: String, link: Link?, evaluation: Evaluation?, context: LinkContext, reason: PickerReason) {
        self.text = text
        self.link = link
        self.evaluation = evaluation
        self.context = context
        self.reason = reason
    }
}

public enum Route: Sendable, Equatable {
    /// Not http(s): logged by scheme and dropped (SPEC §3.1).
    case drop(LinkRejection)
    case ask(PendingLink)
    case handoff(Link, target: String, evaluation: Evaluation)

    /// Scheme, host, rule and target only (hard rule 4).
    public var logLine: String {
        switch self {
        case .drop(let reason):
            return "dropped: \(reason)"
        case .ask(let pending):
            guard let link = pending.link else {
                if case .invalid(let reason) = pending.reason { return "picker: \(reason)" }
                return "picker"
            }
            let why = switch pending.reason {
            case .rule(let name): "rule \"\(name)\""
            case .unmatched: "no rule"
            case .option: "Option held"
            case .invalid(let reason): "\(reason)"
            case .handoffFailed: "handoff failed"
            }
            return "\(link.redacted) → picker (\(why))"
        case .handoff(let link, let target, let evaluation):
            let rule = evaluation.decidingRule.map { "rule \"\(evaluation.reports[$0].name)\"" } ?? "no rule"
            return "\(link.redacted) → \(target) (\(rule))"
        }
    }
}

public func decide(_ text: String, _ context: LinkContext, _ config: Config, _ environment: RoutingEnvironment) -> Route {
    let parsed: Link
    switch Link.parse(text) {
    case .success(let link):
        parsed = link
    case .failure(let reason):
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard start.hasPrefix("http:") || start.hasPrefix("https:") else { return .drop(reason) }
        return .ask(PendingLink(text: text, link: nil, evaluation: nil, context: context, reason: .invalid(reason)))
    }
    let link = config.clean.tracking ? parsed.cleaned() : parsed
    let evaluation = evaluate(link, context, config)
    switch evaluation.decision {
    case .target(let id):
        return .handoff(link, target: id, evaluation: evaluation)
    case .ask:
        let reason: PickerReason = if evaluation.optionHeld {
            .option
        } else if let rule = evaluation.decidingRule {
            .rule(config.rules[rule].name)
        } else {
            .unmatched
        }
        return .ask(PendingLink(text: link.text, link: link, evaluation: evaluation, context: context, reason: reason))
    }
}

// MARK: Handoff plan (SPEC §5.2)

public enum HandoffPlan: Sendable, Equatable {
    /// `NSWorkspace.open([url], withApplicationAt:)`.
    case open(url: URL, bundleID: String)
    /// A Chromium profile: `openApplication` with these arguments when the browser is not running, `posix_spawn`
    /// of its executable when it is. The URL is always the last argument, after `--` (hard rule 7).
    case profile(bundleID: String, arguments: [String])

    public var bundleID: String {
        switch self {
        case .open(_, let bundleID), .profile(let bundleID, _): bundleID
        }
    }

    public static func make(_ target: Target, _ link: Link, _ environment: RoutingEnvironment) -> Result<HandoffPlan, PlanFailure> {
        guard !Wend.isWend(target.bundleID) else { return .failure(.isWend) }
        switch target.kind {
        case .browser(let bundleID, nil):
            return .success(.open(url: link.url, bundleID: bundleID))
        case .browser(let bundleID, let profile?):
            if let known = environment.profiles[bundleID], !known.contains(profile) {
                // Chromium would create a new empty profile for an unknown directory.
                return .failure(.profileNotListed(profile))
            }
            return .success(.profile(bundleID: bundleID, arguments: ["--profile-directory=\(profile)", "--", link.text]))
        case .app(let bundleID, let kind):
            guard let kind else { return .success(.open(url: link.url, bundleID: bundleID)) }
            guard let rewritten = rewrite(link, kind, slackTeams: environment.slackTeams) else { return .failure(.rewriteDoesNotApply) }
            return .success(.open(url: rewritten, bundleID: bundleID))
        }
    }
}

public enum PlanFailure: Error, Sendable, Equatable, CustomStringConvertible {
    case rewriteDoesNotApply
    case profileNotListed(String)
    case isWend

    public var description: String {
        switch self {
        case .rewriteDoesNotApply: "rewrite does not apply"
        case .profileNotListed(let profile): "profile \(profile) is not listed in the browser's Local State"
        case .isWend: "target is Wend itself"
        }
    }
}

// MARK: Handoff chain (SPEC §1.1, §5.4)

public enum LaunchResult: Sendable, Equatable {
    case success
    /// Never contains the URL.
    case failure(String)
}

public protocol Launcher: Sendable {
    func launch(_ plan: HandoffPlan) async -> LaunchResult
}

public struct Delivery: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public var target: String
        public var failure: String?
    }

    public enum Result: Sendable, Equatable {
        case delivered(String)
        case needsPicker
    }

    public var host: String
    public var steps: [Step]
    public var result: Result
    /// The config's chain failed and the fallback took the link: the owner is told (SPEC §1.1).
    public var usedFallback: Bool

    public var notice: String? {
        guard usedFallback, case .delivered(let target) = result, let first = steps.first else { return nil }
        return "Opened \(host) in \(target): \(first.target) failed"
    }

    public func logLines(_ link: Link) -> [String] {
        steps.map { "\(link.redacted) → \($0.target): \($0.failure.map { "failed: \($0)" } ?? "ok")" }
    }
}

public struct HandoffRunner: Sendable {
    public static let timeout: Duration = .seconds(10)

    private let launcher: any Launcher
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(launcher: any Launcher, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.launcher = launcher
        self.sleep = sleep
    }

    /// The target, its `else` chain, then the fallback; `needsPicker` when all of them failed. Each target is
    /// tried at most once, so a looping config still ends.
    public func deliver(_ link: Link, to target: String, _ config: Config, _ environment: RoutingEnvironment) async -> Delivery {
        var tried: Set<String> = []
        var steps: [Delivery.Step] = []
        var next: String? = target
        while let id = next, tried.insert(id).inserted {
            let failure = await attempt(id, link, config, environment)
            steps.append(Delivery.Step(target: id, failure: failure))
            if failure == nil { return Delivery(host: link.host, steps: steps, result: .delivered(id), usedFallback: false) }
            next = config.target(id)?.elseTarget
        }
        if tried.insert(config.fallback).inserted {
            let failure = await attempt(config.fallback, link, config, environment)
            steps.append(Delivery.Step(target: config.fallback, failure: failure))
            if failure == nil { return Delivery(host: link.host, steps: steps, result: .delivered(config.fallback), usedFallback: true) }
        }
        return Delivery(host: link.host, steps: steps, result: .needsPicker, usedFallback: false)
    }

    private func attempt(_ id: String, _ link: Link, _ config: Config, _ environment: RoutingEnvironment) async -> String? {
        guard let target = config.target(id) else { return "not a target" }
        switch HandoffPlan.make(target, link, environment) {
        case .failure(let reason):
            return "\(reason)"
        case .success(let plan):
            if case .failure(let reason) = await launchWithDeadline(plan) { return reason }
            return nil
        }
    }

    /// A launcher that never answers counts as a failure; the chain goes on without it.
    private func launchWithDeadline(_ plan: HandoffPlan) async -> LaunchResult {
        let once = Once()
        let launcher = launcher
        let sleep = sleep
        return await withCheckedContinuation { continuation in
            let work = Task {
                let result = await launcher.launch(plan)
                if once.claim() { continuation.resume(returning: result) }
            }
            Task {
                try? await sleep(Self.timeout)
                guard once.claim() else { return }
                work.cancel()
                continuation.resume(returning: .failure("no answer within \(Self.timeout.components.seconds) s"))
            }
        }
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            defer { claimed = true }
            return !claimed
        }
    }
}

// MARK: Picker queue (SPEC §3.1)

/// Links that need the picker, in arrival order; links a rule decides never wait here.
public struct PickerQueue: Sendable {
    public private(set) var current: PendingLink?
    private var queue: [PendingLink] = []

    public init() {}

    /// The number behind the shown one ("+N more").
    public var waiting: Int { queue.count }

    /// `true` when the link is shown now.
    public mutating func add(_ link: PendingLink) -> Bool {
        guard current != nil else {
            current = link
            return true
        }
        queue.append(link)
        return false
    }

    /// Closes the shown link and returns the next one, now shown.
    public mutating func next() -> PendingLink? {
        current = queue.isEmpty ? nil : queue.removeFirst()
        return current
    }
}
