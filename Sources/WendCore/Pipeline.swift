import Foundation

/// What routing needs besides the config: Slack team ids and the Chromium profiles discovery could read.
public struct RoutingEnvironment: Sendable, Equatable {
    /// Workspace domain (lowercased) → team id.
    public var slackTeams: [String: String]
    /// Lowercased browser bundle id → profile directories, only for browsers whose `Local State` was read.
    public var profiles: [String: [String]]

    public init(slackTeams: [String: String], profiles: [String: [String]]) {
        self.slackTeams = slackTeams
        self.profiles = Dictionary(profiles.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { $0 + $1 })
    }

    /// Discovered workspaces, overridden by the config's `slackWorkspaces` (SPEC §6.2).
    public init(config: Config, discovery: DiscoveryReport) {
        var teams: [String: String] = [:]
        for workspace in discovery.slackWorkspaces + config.slackWorkspaces { teams[workspace.domain.lowercased()] = workspace.id }
        var profiles: [String: [String]] = [:]
        for browser in discovery.browsers {
            if let read = browser.profiles { profiles[browser.bundleID] = read.map(\.directory) }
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
    /// Every handoff of the chain failed (SPEC §1.1): these target ids, in the order tried.
    case handoffFailed([String])
    /// This target may already show the link, so nothing else was tried (SPEC §5.4); `failed` were tried before it.
    case handoffUncertain(String, failed: [String])
    /// "Ask every time" was on (SPEC §7.2).
    case askEveryTime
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

    /// A generated rule name can include a folder chosen in the picker.
    private static func loggedRule(_ name: String) -> String {
        name.contains(where: { "/?#".contains($0) }) ? "rule match" : "rule \"\(name)\""
    }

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
            case .rule(let name): Self.loggedRule(name)
            case .unmatched: "no rule"
            case .option: "Option held"
            case .invalid(let reason): "\(reason)"
            case .handoffFailed: "handoff failed"
            case .handoffUncertain: "handoff not confirmed"
            case .askEveryTime: "ask every time"
            }
            return "\(link.redacted) → picker (\(why))"
        case .handoff(let link, let target, let evaluation):
            let rule = evaluation.decidingRule.map { Self.loggedRule(evaluation.reports[$0].name) } ?? "no rule"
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
            if let known = environment.profiles[bundleID.lowercased()], !known.contains(profile) {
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
    /// The app may or may not have the link: trying another target could open it twice. Never contains the URL.
    case uncertain(String)
}

/// Hands a plan to the system. It always answers: `NSWorkspace` through its completion handler, a spawned
/// Chromium within 5 s (SPEC §5.4). The runner adds no deadline of its own, so a late answer can never make
/// a link open twice.
public protocol Launcher: Sendable {
    func launch(_ plan: HandoffPlan) async -> LaunchResult
}

public struct Delivery: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public var target: String
        public var failure: String?
        /// The rewrite did not apply: `else` is the intended route, not a failure to report.
        public var routine = false
        /// Why it is not known whether the target took the link; the chain stops here.
        public var uncertainty: String?
    }

    public enum Result: Sendable, Equatable {
        case delivered(String)
        /// This target may have the link; only the owner can tell, so the picker asks.
        case uncertain(String)
        case needsPicker
    }

    public var host: String
    public var steps: [Step]
    public var result: Result

    /// A handoff really failed and another target took the link: the owner is told (SPEC §1.1).
    public var recovered: Bool {
        guard case .delivered = result else { return false }
        return steps.contains { $0.failure != nil && !$0.routine }
    }

    public var failedTargets: [String] {
        steps.filter { $0.failure != nil && !$0.routine }.map(\.target)
    }

    /// Why the link goes back to the picker; `nil` once it was delivered.
    public var pickerReason: PickerReason? {
        switch result {
        case .delivered: nil
        case .uncertain(let target): .handoffUncertain(target, failed: failedTargets)
        case .needsPicker: .handoffFailed(failedTargets)
        }
    }

    public var notice: String? { notice(naming: { $0 }) }

    public func notice(naming name: (String) -> String) -> String? {
        guard case .delivered(let target) = result, let failed = failedTargets.first else { return nil }
        return "Opened \(host) in \(name(target)): \(name(failed)) failed"
    }

    public func logLines(_ link: Link) -> [String] {
        steps.map { step in
            let outcome = step.failure.map { "failed: \($0)" } ?? step.uncertainty.map { "not confirmed: \($0)" } ?? "ok"
            return "\(link.redacted) → \(step.target): \(outcome)"
        }
    }
}

public struct HandoffRunner: Sendable {
    private let launcher: any Launcher

    public init(launcher: any Launcher) {
        self.launcher = launcher
    }

    /// The target, its `else` chain, then the fallback; `needsPicker` when all of them failed. An uncertain
    /// target ends the chain. Each target is tried at most once, so a looping config still ends.
    public func deliver(_ link: Link, to target: String, _ config: Config, _ environment: RoutingEnvironment) async -> Delivery {
        var tried: Set<String> = []
        var steps: [Delivery.Step] = []
        var next: String? = target
        while let id = next, tried.insert(id).inserted {
            let step = await attempt(id, link, config, environment)
            steps.append(step)
            if let result = Self.end(step) { return Delivery(host: link.host, steps: steps, result: result) }
            next = config.target(id)?.elseTarget
        }
        if tried.insert(config.fallback).inserted {
            let step = await attempt(config.fallback, link, config, environment)
            steps.append(step)
            if let result = Self.end(step) { return Delivery(host: link.host, steps: steps, result: result) }
        }
        return Delivery(host: link.host, steps: steps, result: .needsPicker)
    }

    /// The chain ends unless the step failed.
    private static func end(_ step: Delivery.Step) -> Delivery.Result? {
        if step.failure != nil { return nil }
        return step.uncertainty == nil ? .delivered(step.target) : .uncertain(step.target)
    }

    private func attempt(_ id: String, _ link: Link, _ config: Config, _ environment: RoutingEnvironment) async -> Delivery.Step {
        guard let target = config.target(id) else { return Delivery.Step(target: id, failure: "not a target") }
        switch HandoffPlan.make(target, link, environment) {
        case .failure(let reason):
            return Delivery.Step(target: id, failure: "\(reason)", routine: reason == .rewriteDoesNotApply)
        case .success(let plan):
            switch await launcher.launch(plan) {
            case .success: return Delivery.Step(target: id)
            case .failure(let reason): return Delivery.Step(target: id, failure: reason)
            case .uncertain(let reason): return Delivery.Step(target: id, uncertainty: reason)
            }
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
