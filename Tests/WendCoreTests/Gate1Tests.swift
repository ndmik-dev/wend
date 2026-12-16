import Foundation
import Testing
@testable import WendCore

private func link(_ text: String) throws -> Link { try Link.parse(text).get() }

@Suite struct Gate1Tests {
    // 1: query ranges from Foundation point into the punycoded string.
    @Test(arguments: [
        ("https://bücher.de/path?utm_source=x&keep=1", "https://bücher.de/path?keep=1"),
        ("https://пример.рф/?utm_source=x", "https://пример.рф/"),
        ("https://acme.io/ü?utm_source=x&a=1#f?utm_medium=y", "https://acme.io/ü?a=1#f?utm_medium=y"),
        ("https://acme.io/p#frag?utm_source=x", "https://acme.io/p#frag?utm_source=x"),
    ])
    func cleaningIDNAndUnicode(text: String, expected: String) throws {
        #expect(try link(text).cleaned().text == expected)
    }

    // 2: an empty profile list that was read means no profile exists; bundle ids compare without case.
    @Test func readButEmptyProfilesListsNothing() throws {
        let discovery = DiscoveryReport(
            browsers: [InstalledBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", profiles: [])],
            slackWorkspaces: [], problems: [])
        let config = Config(fallback: "x", targets: [Target(id: "x", kind: .browser(bundleID: "com.google.chrome", profile: "Profile 2"))])
        let environment = RoutingEnvironment(config: config, discovery: discovery)
        #expect(HandoffPlan.make(config.targets[0], try link("https://a.io/"), environment) == .failure(.profileNotListed("Profile 2")))
        let unread = RoutingEnvironment(config: config, discovery: DiscoveryReport(
            browsers: [InstalledBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", profiles: nil)],
            slackWorkspaces: [], problems: []))
        #expect(HandoffPlan.make(config.targets[0], try link("https://a.io/"), unread)
                == .success(.profile(bundleID: "com.google.chrome", arguments: ["--profile-directory=Profile 2", "--", "https://a.io/"])))
    }

    // 3: browsers resolve dot segments before loading.
    @Test(arguments: [
        ("https://acme.io/acme/../northwind/doc", "/northwind/doc"),
        ("https://acme.io/acme/%2e%2e/northwind/doc", "/northwind/doc"),
        ("https://acme.io/acme/%2E%2E/northwind", "/northwind"),
        ("https://acme.io/a/./b/.", "/a/b/"),
        ("https://acme.io/a/b/..", "/a/"),
        ("https://acme.io/../../x", "/x"),
        ("https://acme.io/a/..b/c", "/a/..b/c"),
    ])
    func dotSegmentsAreResolved(text: String, path: String) throws {
        #expect(try link(text).path == path)
    }

    @Test func dotSegmentsCannotPickTheWrongProfile() throws {
        let rule = Rule(name: "Acme", path: ["/acme/**"], open: .target("acme"))
        #expect(!rule.matches(try link("https://git.io/acme/../northwind/doc"), LinkContext()))
    }

    // 4: profiles only for browsers whose profiles Wend knows how to open.
    @Test func profileOnNonChromiumBrowserIsAConfigError() {
        let text = """
            { version: 1, fallback: "x", targets: [
              { id: "x", browser: "com.apple.Safari", profile: "Profile 9" },
              { id: "y", browser: "COM.GOOGLE.CHROME", profile: "Profile 2" },
            ] }
            """
        do {
            _ = try Config.parse(Data(text.utf8))
            Issue.record("accepted")
        } catch {
            #expect(error.messages == [#"targets[0] "x": "profile" works with Chrome and Helium only"#])
        }
    }

    // 8: IPv6 literals can be configured.
    @Test func ipv6HostPattern() throws {
        let config = try Config.parse(Data(#"{ version: 1, fallback: "x", targets: [{ id: "x", browser: "a.b" }], rules: [{ name: "v6", host: "[::1]", open: "x" }] }"#.utf8))
        #expect(config.rules[0].matches(try link("http://[::1]:8080/"), LinkContext()))
        #expect(!config.rules[0].matches(try link("http://[::2]/"), LinkContext()))
    }
}

private actor ScriptedLauncher: Launcher {
    var results: [String: LaunchResult]
    var delay: Duration?
    private(set) var plans: [HandoffPlan] = []

    init(_ results: [String: LaunchResult], delay: Duration? = nil) {
        self.results = results
        self.delay = delay
    }

    func launch(_ plan: HandoffPlan) async -> LaunchResult {
        plans.append(plan)
        if let delay { try? await Task.sleep(for: delay) }
        return results[plan.bundleID] ?? .success
    }
}

@Suite struct Gate1DeliveryTests {
    private let config = Config(fallback: "helium", targets: [
        Target(id: "slack", kind: .app(bundleID: "com.tinyspeck.slackmacgap", rewrite: .slack), elseTarget: "helium"),
        Target(id: "helium", kind: .browser(bundleID: "net.imput.helium", profile: nil)),
    ])
    private let environment = RoutingEnvironment(slackTeams: ["acme": "T0ACME0001"], profiles: [:])

    // 5: a slow answer is awaited; nothing else is started meanwhile.
    @Test func slowSuccessIsAwaited() async throws {
        let launcher = ScriptedLauncher([:], delay: .milliseconds(100))
        let delivery = await HandoffRunner(launcher: launcher).deliver(try link("https://acme.slack.com/archives/C0ACME00001"),
                                                                       to: "slack", config, environment)
        #expect(delivery.result == .delivered("slack"))
        #expect(await launcher.plans.count == 1)
    }

    // 6: a real failure is announced even when `else` is the fallback.
    @Test func failureThroughElseIsAnnounced() async throws {
        let launcher = ScriptedLauncher(["com.tinyspeck.slackmacgap": .failure("app not found")])
        let delivery = await HandoffRunner(launcher: launcher).deliver(try link("https://acme.slack.com/archives/C0ACME00001"),
                                                                       to: "slack", config, environment)
        #expect(delivery.result == .delivered("helium"))
        #expect(delivery.recovered)
        #expect(delivery.notice == "Opened acme.slack.com in helium: slack failed")
    }

    @Test func rewriteMissIsRoutineAndQuiet() async throws {
        let delivery = await HandoffRunner(launcher: ScriptedLauncher([:])).deliver(try link("https://acme.slack.com/help"),
                                                                                  to: "slack", config, environment)
        #expect(delivery.result == .delivered("helium"))
        #expect(!delivery.recovered)
        #expect(delivery.notice == nil)
    }
}
