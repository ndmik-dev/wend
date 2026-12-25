import Foundation
import Testing
@testable import WendCore

/// Records every plan and answers by bundle id; never launches anything.
private actor FakeLauncher: Launcher {
    var results: [String: LaunchResult]
    private(set) var plans: [HandoffPlan] = []

    init(_ results: [String: LaunchResult] = [:]) {
        self.results = results
    }

    func launch(_ plan: HandoffPlan) async -> LaunchResult {
        plans.append(plan)
        return results[plan.bundleID] ?? .success
    }
}

private let chrome = "com.google.Chrome"
private let helium = "net.imput.helium"
private let slackApp = "com.tinyspeck.slackmacgap"

private let config = Config(
    fallback: "helium",
    targets: [
        Target(id: "acme", kind: .browser(bundleID: chrome, profile: "Profile 2")),
        Target(id: "helium", kind: .browser(bundleID: helium, profile: nil)),
        Target(id: "slack", kind: .app(bundleID: slackApp, rewrite: .slack), elseTarget: "acme"),
        Target(id: "zoom", kind: .app(bundleID: "us.zoom.xos", rewrite: nil)),
    ],
    rules: [
        Rule(name: "Slack", host: ["*.slack.com"], open: .target("slack")),
        Rule(name: "Acme tools", host: ["*.acme.io"], open: .target("acme")),
        Rule(name: "Meet", host: ["meet.google.com"], open: .ask),
        Rule(name: "Zoom", host: ["*.zoom.us"], open: .target("zoom")),
    ])

private let environment = RoutingEnvironment(slackTeams: ["acme": "T0ACME0001"], profiles: [chrome: ["Default", "Profile 2"]])

private func runner(_ launcher: FakeLauncher) -> HandoffRunner {
    HandoffRunner(launcher: launcher)
}

@Suite struct DecideTests {
    @Test func ruleDecides() {
        guard case .handoff(let link, let target, let evaluation) = decide("https://jira.acme.io/x?utm_source=a&id=1", LinkContext(), config, environment)
        else { Issue.record("no handoff"); return }
        #expect(target == "acme")
        #expect(link.text == "https://jira.acme.io/x?id=1")
        #expect(evaluation.decidingRule == 1)
    }

    @Test func cleaningCanBeOff() {
        var noClean = config
        noClean.clean.tracking = false
        guard case .handoff(let link, _, _) = decide("https://jira.acme.io/x?utm_source=a", LinkContext(), noClean, environment)
        else { Issue.record("no handoff"); return }
        #expect(link.text == "https://jira.acme.io/x?utm_source=a")
    }

    @Test func askRuleUnmatchedAndOptionGoToThePicker() {
        guard case .ask(let meet) = decide("https://meet.google.com/abc", LinkContext(), config, environment) else { Issue.record("meet"); return }
        #expect(meet.reason == .rule("Meet"))
        guard case .ask(let other) = decide("https://example.org/", LinkContext(), config, environment) else { Issue.record("unmatched"); return }
        #expect(other.reason == .unmatched)
        guard case .ask(let option) = decide("https://jira.acme.io/", LinkContext(option: true), config, environment) else { Issue.record("option"); return }
        #expect(option.reason == .option)
        #expect(option.evaluation?.matches == [1])
    }

    @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "--profile-directory=Default", "slack://open", ""])
    func otherSchemesAreDropped(text: String) {
        guard case .drop = decide(text, LinkContext(), config, environment) else { Issue.record("not dropped: \(text)"); return }
    }

    @Test(arguments: ["https://acme.io/a b", "HTTPS://acme.io\\@evil.io/", "http://", "https://acme.io/" + String(repeating: "x", count: 40_000)])
    func brokenHTTPLinksAreNeverLost(text: String) {
        guard case .ask(let pending) = decide(text, LinkContext(), config, environment) else { Issue.record("lost: \(text.prefix(40))"); return }
        #expect(pending.link == nil)
        #expect(pending.text == text)
        if case .invalid = pending.reason {} else { Issue.record("reason") }
    }
}

@Suite struct HandoffPlanTests {
    private func link(_ text: String) -> Link { try! Link.parse(text).get() }

    @Test func browserWithoutProfile() {
        #expect(HandoffPlan.make(config.target("helium")!, link("https://a.io/"), environment)
                == .success(.open(url: URL(string: "https://a.io/")!, bundleID: helium)))
    }

    @Test func chromiumProfileArgumentsEndWithDashDashAndTheURL() {
        let plan = HandoffPlan.make(config.target("acme")!, link("https://a.io/x?y=1#z"), environment)
        #expect(plan == .success(.profile(bundleID: chrome, arguments: ["--profile-directory=Profile 2", "--", "https://a.io/x?y=1#z"])))
    }

    @Test func profileNotListedFailsBeforeLaunch() {
        let missing = Target(id: "gone", kind: .browser(bundleID: chrome, profile: "Profile 9"))
        #expect(HandoffPlan.make(missing, link("https://a.io/"), environment) == .failure(.profileNotListed("Profile 9")))
        let unknownDiscovery = RoutingEnvironment(slackTeams: [:], profiles: [:])
        #expect(HandoffPlan.make(missing, link("https://a.io/"), unknownDiscovery)
                == .success(.profile(bundleID: chrome, arguments: ["--profile-directory=Profile 9", "--", "https://a.io/"])))
    }

    @Test func appWithRewrite() {
        #expect(HandoffPlan.make(config.target("slack")!, link("https://acme.slack.com/archives/C0ACME00001"), environment)
                == .success(.open(url: URL(string: "slack://channel?team=T0ACME0001&id=C0ACME00001")!, bundleID: slackApp)))
        #expect(HandoffPlan.make(config.target("slack")!, link("https://acme.slack.com/help"), environment)
                == .failure(.rewriteDoesNotApply))
    }

    @Test func appWithoutRewriteGetsTheLink() {
        #expect(HandoffPlan.make(config.target("zoom")!, link("https://acme.zoom.us/j/1"), environment)
                == .success(.open(url: URL(string: "https://acme.zoom.us/j/1")!, bundleID: "us.zoom.xos")))
    }

    @Test func wendIsNeverATarget() {
        let wend = Target(id: "self", kind: .browser(bundleID: "dev.ndmik.wend", profile: nil))
        #expect(HandoffPlan.make(wend, link("https://a.io/"), environment) == .failure(.isWend))
    }
}

@Suite struct DeliveryTests {
    private func link(_ text: String) -> Link { try! Link.parse(text).get() }

    @Test func success() async {
        let launcher = FakeLauncher()
        let delivery = await runner(launcher).deliver(link("https://jira.acme.io/"), to: "acme", config, environment)
        #expect(delivery.result == .delivered("acme"))
        #expect(!delivery.recovered)
        #expect(await launcher.plans.count == 1)
    }

    @Test func rewriteMissGoesToElse() async {
        let launcher = FakeLauncher()
        let delivery = await runner(launcher).deliver(link("https://acme.slack.com/help"), to: "slack", config, environment)
        #expect(delivery.result == .delivered("acme"))
        #expect(delivery.steps.map(\.target) == ["slack", "acme"])
        #expect(delivery.steps[0].failure == "rewrite does not apply")
        #expect(!delivery.recovered)
        #expect(await launcher.plans.map(\.bundleID) == [chrome])
    }

    @Test func failureWalksElseThenFallback() async {
        let launcher = FakeLauncher([slackApp: .failure("app not found"), chrome: .failure("exit status 1")])
        let delivery = await runner(launcher).deliver(link("https://acme.slack.com/archives/C0ACME00001"), to: "slack", config, environment)
        #expect(delivery.result == .delivered("helium"))
        #expect(delivery.steps.map(\.target) == ["slack", "acme", "helium"])
        #expect(delivery.steps.map(\.failure) == ["app not found", "exit status 1", nil])
        #expect(delivery.recovered)
        #expect(delivery.notice == "Opened acme.slack.com in helium: slack failed")
        #expect(delivery.notice(naming: Target.displayName) == "Opened acme.slack.com in Helium: Slack failed")
    }

    @Test func rewriteMissIsNotAnAppFailure() async {
        let launcher = FakeLauncher([chrome: .failure("spawn error 2"), helium: .failure("app not found")])
        let delivery = await runner(launcher).deliver(link("https://acme.slack.com/help"), to: "slack", config, environment)
        #expect(delivery.failedTargets == ["acme", "helium"])
    }

    @Test func everythingFailsEndsInThePicker() async {
        let launcher = FakeLauncher([chrome: .failure("spawn error 2"), helium: .failure("app not found")])
        let delivery = await runner(launcher).deliver(link("https://jira.acme.io/"), to: "acme", config, environment)
        #expect(delivery.result == .needsPicker)
        #expect(delivery.steps.map(\.target) == ["acme", "helium"])
        #expect(delivery.notice == nil)
    }

    /// The browser may be showing the link already: a second target would open it twice.
    @Test func uncertainHandoffStopsTheChain() async {
        let launcher = FakeLauncher([chrome: .uncertain("no exit within 5 s")])
        let page = link("https://jira.acme.io/x")
        let delivery = await runner(launcher).deliver(page, to: "acme", config, environment)
        #expect(delivery.result == .uncertain("acme"))
        #expect(await launcher.plans.map(\.bundleID) == [chrome])
        #expect(!delivery.recovered)
        #expect(delivery.notice == nil)
        #expect(delivery.failedTargets.isEmpty)
        #expect(delivery.pickerReason == .handoffUncertain("acme", failed: []))
        #expect(delivery.logLines(page) == ["https://jira.acme.io → acme: not confirmed: no exit within 5 s"])
    }

    @Test func uncertainAfterAFailureNamesBoth() async {
        let launcher = FakeLauncher([slackApp: .failure("app not found"), chrome: .uncertain("no exit within 5 s")])
        let delivery = await runner(launcher).deliver(link("https://acme.slack.com/archives/C0ACME00001"), to: "slack", config, environment)
        #expect(delivery.pickerReason == .handoffUncertain("acme", failed: ["slack"]))
        #expect(await launcher.plans.map(\.bundleID) == [slackApp, chrome])
    }

    @Test func uncertainFallbackIsNotAFailure() async {
        let launcher = FakeLauncher([chrome: .failure("exit status 1"), helium: .uncertain("no exit within 5 s")])
        let delivery = await runner(launcher).deliver(link("https://jira.acme.io/"), to: "acme", config, environment)
        #expect(delivery.result == .uncertain("helium"))
    }

    @Test func pickerReasonFollowsTheResult() async {
        let page = link("https://jira.acme.io/")
        #expect(await runner(FakeLauncher()).deliver(page, to: "acme", config, environment).pickerReason == nil)
        let failing = FakeLauncher([chrome: .failure("exit status 1"), helium: .failure("app not found")])
        #expect(await runner(failing).deliver(page, to: "acme", config, environment).pickerReason == .handoffFailed(["acme", "helium"]))
    }

    @Test func fallbackIsNotTriedTwice() async {
        let launcher = FakeLauncher([helium: .failure("app not found")])
        let delivery = await runner(launcher).deliver(link("https://a.io/"), to: "helium", config, environment)
        #expect(delivery.result == .needsPicker)
        #expect(delivery.steps.map(\.target) == ["helium"])
        #expect(await launcher.plans.count == 1)
    }

    @Test func profileNotListedIsASkippedStep() async {
        var broken = config
        broken.targets[0] = Target(id: "acme", kind: .browser(bundleID: chrome, profile: "Profile 9"))
        let launcher = FakeLauncher()
        let delivery = await runner(launcher).deliver(link("https://jira.acme.io/"), to: "acme", broken, environment)
        #expect(delivery.steps.first?.failure == "profile Profile 9 is not listed in the browser's Local State")
        #expect(delivery.result == .delivered("helium"))
        #expect(await launcher.plans.map(\.bundleID) == [helium])
    }

    @Test func elseLoopNeverLoops() async {
        // Validation rejects this; the runner must still end.
        let looping = Config(fallback: "a", targets: [
            Target(id: "a", kind: .app(bundleID: "x.a", rewrite: nil), elseTarget: "b"),
            Target(id: "b", kind: .app(bundleID: "x.b", rewrite: nil), elseTarget: "a"),
        ])
        let launcher = FakeLauncher(["x.a": .failure("no"), "x.b": .failure("no")])
        let delivery = await runner(launcher).deliver(link("https://a.io/"), to: "a", looping, environment)
        #expect(delivery.result == .needsPicker)
        #expect(delivery.steps.map(\.target) == ["a", "b"])
    }

    @Test func unknownTargetGoesToFallback() async {
        let delivery = await runner(FakeLauncher()).deliver(link("https://a.io/"), to: "nope", config, environment)
        #expect(delivery.steps.map(\.target) == ["nope", "helium"])
        #expect(delivery.result == .delivered("helium"))
    }

    @Test func flagLookingTextNeverReachesTheLauncher() async {
        let launcher = FakeLauncher()
        if case .handoff = decide("--profile-directory=Default", LinkContext(), config, environment) {
            Issue.record("a flag was routed")
        }
        #expect(await launcher.plans.isEmpty)
    }
}

@Suite struct PrivacyTests {
    private let secret = "https://jira.acme.io/secret/path?token=abc#frag"

    @Test func logLinesCarryHostAndNamesOnly() async {
        let route = decide(secret, LinkContext(), config, environment)
        let launcher = FakeLauncher([chrome: .failure("exit status 1")])
        guard case .handoff(let link, let target, _) = route else { Issue.record("no handoff"); return }
        let delivery = await runner(launcher).deliver(link, to: target, config, environment)
        let lines = [route.logLine] + delivery.logLines(link) + [delivery.notice ?? ""]
        for line in lines {
            #expect(!line.contains("secret"))
            #expect(!line.contains("token"))
            #expect(!line.contains("frag"))
            #expect(!line.contains("/path"))
        }
        #expect(route.logLine == #"https://jira.acme.io → acme (rule "Acme tools")"#)
    }

    @Test func otherLogLines() {
        #expect(decide("javascript:alert('x')", LinkContext(), config, environment).logLine == "dropped: not http(s): javascript")
        #expect(decide("https://example.org/a?b", LinkContext(), config, environment).logLine == "https://example.org → picker (no rule)")
        #expect(decide("https://a.io/ x", LinkContext(), config, environment).logLine == "picker: contains whitespace or control characters")
    }
}

@Suite struct PickerQueueTests {
    private func pending(_ n: Int) -> PendingLink {
        PendingLink(text: "https://a.io/\(n)", link: nil, evaluation: nil, context: LinkContext(), reason: .unmatched)
    }

    @Test func queueInArrivalOrder() {
        var queue = PickerQueue()
        #expect(queue.add(pending(1)) == true)
        #expect(queue.add(pending(2)) == false)
        #expect(queue.add(pending(3)) == false)
        #expect(queue.current?.text == "https://a.io/1")
        #expect(queue.waiting == 2)
        #expect(queue.next()?.text == "https://a.io/2")
        #expect(queue.waiting == 1)
        #expect(queue.next()?.text == "https://a.io/3")
        #expect(queue.next() == nil)
        #expect(queue.current == nil)
        #expect(queue.add(pending(4)) == true)
    }
}
