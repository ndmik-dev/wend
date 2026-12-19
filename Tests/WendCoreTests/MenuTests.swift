import Foundation
import Testing
@testable import WendCore

private let start = Date(timeIntervalSince1970: 2_000_000)

private func link(_ text: String) -> Link {
    guard case .success(let link) = Link.parse(text) else { fatalError(text) }
    return link
}

@Suite struct RecentLinksTests {
    @Test func recentRulesIdentifyThePreviousBrowserByBundle() {
        let config = Config.withoutFile(previousBrowser: "com.google.Chrome")
        #expect(config.recentTargetID("default") == "picked com.google.Chrome")
        let manual = Config(fallback: "default", targets: config.targets)
        #expect(manual.recentTargetID("default") == "default")
    }

    @Test func holdsHostAndTargetOnly() {
        var recent = RecentLinks()
        recent.record(link("https://jira.acme.io/browse/AC-142?token=secret#c"), target: "Acme")
        #expect(recent.entries == [RecentLinks.Entry(host: "jira.acme.io", target: "Acme")])
        let stored = String(describing: recent)
        #expect(!stored.contains("browse"))
        #expect(!stored.contains("secret"))
    }

    @Test func lastFiveNewestFirst() {
        var recent = RecentLinks()
        for index in 1...7 { recent.record(link("https://h\(index).northwind.io/"), target: "Kate") }
        #expect(recent.entries.map(\.host) == ["h7.northwind.io", "h6.northwind.io", "h5.northwind.io", "h4.northwind.io", "h3.northwind.io"])
    }
}

@Suite struct AskEveryTimeTests {
    @Test func offByDefault() {
        #expect(!AskEveryTime().isActive(at: start))
        #expect(AskEveryTime().minutesLeft(at: start) == nil)
    }

    @Test func endsAfterItsDuration() {
        var ask = AskEveryTime()
        ask.start(minutes: 15, at: start)
        #expect(ask.isActive(at: start.addingTimeInterval(15 * 60 - 1)))
        #expect(!ask.isActive(at: start.addingTimeInterval(15 * 60)))
        #expect(ask.minutes == 15)
    }

    @Test func minutesLeftRoundUp() {
        var ask = AskEveryTime()
        ask.start(minutes: 15, at: start)
        #expect(ask.minutesLeft(at: start) == 15)
        #expect(ask.minutesLeft(at: start.addingTimeInterval(3 * 60 + 10)) == 12)
        #expect(ask.minutesLeft(at: start.addingTimeInterval(15 * 60 - 1)) == 1)
        #expect(ask.minutesLeft(at: start.addingTimeInterval(15 * 60)) == nil)
    }

    @Test func stopAndRestart() {
        var ask = AskEveryTime()
        ask.start(minutes: 15, at: start)
        ask.stop()
        #expect(!ask.isActive(at: start))
        #expect(ask.minutes == nil)
        ask.start(minutes: 60, at: start)
        #expect(ask.minutesLeft(at: start.addingTimeInterval(60)) == 59)
        #expect(ask.minutes == 60)
    }
}

@Suite struct AskEveryTimeRouteTests {
    private let config = Config(
        fallback: "helium",
        targets: [Target(id: "helium", kind: .browser(bundleID: "net.imput.helium", profile: nil))],
        rules: [Rule(name: "Northwind", host: ["northwind.io"], open: .target("helium"))])
    private let environment = RoutingEnvironment(slackTeams: [:], profiles: [:])

    @Test func ruleDecisionBecomesAQuestion() {
        let context = LinkContext(source: Source(bundleID: "com.apple.iCal", confidence: .high))
        let route = decide("https://northwind.io/a", context, config, environment).askingEveryTime(context)
        guard case .ask(let pending) = route else { Issue.record("no picker"); return }
        #expect(pending.reason == .askEveryTime)
        #expect(pending.evaluation?.decidingRule == 0)
        #expect(pending.context == context)
        #expect(route.logLine == "https://northwind.io → picker (ask every time)")
    }

    @Test func questionsAndDropsStayAsTheyAre() {
        let ask = decide("https://acme.io/", LinkContext(option: true), config, environment)
        #expect(ask.askingEveryTime(LinkContext()) == ask)
        let drop = decide("ftp://acme.io/", LinkContext(), config, environment)
        #expect(drop.askingEveryTime(LinkContext()) == drop)
    }

    @Test func displayNames() {
        #expect(Target.displayName("northwind-grid") == "Northwind Grid")
        #expect(Target.displayName("kate") == "Kate")
    }
}
