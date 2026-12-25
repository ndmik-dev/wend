import Foundation
import Testing
@testable import WendCore

private let chrome = "com.google.Chrome"
private let helium = "net.imput.helium"
private let slackApp = "com.tinyspeck.slackmacgap"

private let config = Config(
    fallback: "helium",
    targets: [
        Target(id: "acme", kind: .browser(bundleID: chrome, profile: "Profile 2")),
        Target(id: "helium", kind: .browser(bundleID: helium, profile: nil)),
        Target(id: "northwind", kind: .browser(bundleID: chrome, profile: "Profile 3")),
        Target(id: "northwind-grid", kind: .browser(bundleID: helium, profile: "Profile 2")),
        Target(id: "kate", kind: .browser(bundleID: chrome, profile: "Default")),
        Target(id: "slack", kind: .app(bundleID: slackApp, rewrite: .slack), elseTarget: "acme"),
    ],
    rules: [
        Rule(name: "Acme", host: ["*.acme.io"], open: .target("acme")),
        Rule(name: "Ask on Acme", host: ["*.acme.io"], open: .ask),
        Rule(name: "Kate", host: ["*.acme.io"], from: ["com.apple.iCal"], sourceConfidence: .any, open: .target("kate")),
        Rule(name: "Acme again", host: ["*.acme.io"], open: .target("acme")),
    ])

private let discovery = DiscoveryReport(
    browsers: [
        InstalledBrowser(bundleID: chrome, name: "Google Chrome", profiles: [
            BrowserProfile(directory: "Default", name: "Kate", color: 0xFF1A73E8),
            BrowserProfile(directory: "Profile 2", name: "Acme", color: 0xFFD93025),
            BrowserProfile(directory: "Profile 3", name: "Northwind", color: nil),
        ]),
        InstalledBrowser(bundleID: helium, name: "Helium", profiles: [BrowserProfile(directory: "Profile 2", name: "Grid", color: 0xFF188038)]),
        InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: nil),
        InstalledBrowser(bundleID: "org.mozilla.firefox", name: "Firefox", profiles: nil),
    ],
    slackWorkspaces: [], problems: [])

private let names = [slackApp: "Slack", chrome: "Chrome", helium: "Helium"]

private func pending(_ text: String, source: Source? = Source(bundleID: "com.apple.iCal", confidence: .high),
                     option: Bool = false) -> PendingLink {
    let context = LinkContext(source: source, option: option)
    guard case .ask(let pending) = decide(text, context, config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else {
        fatalError("expected the picker for \(text)")
    }
    return pending
}

private func picker(_ link: PendingLink, failed: [String] = []) -> PickerState {
    var link = link
    if !failed.isEmpty { link.reason = .handoffFailed(failed) }
    return PickerState(link, config: config, discovery: discovery, appNames: names)
}

private func actions(_ rows: [PickerRow]) -> [PickerRow.Action] { rows.map(\.action) }

@Suite struct PickerOrderTests {
    @Test func matchesThenFallbackThenTheRestThenDiscoveredBrowsers() {
        let state = picker(pending("https://jira.acme.io/browse/AC-142", option: true))
        #expect(actions(state.rows) == [
            .target("acme"), .target("kate"), .target("helium"),
            .target("northwind"), .target("northwind-grid"), .target("slack"),
            .browser(chrome), .browser("com.apple.Safari"), .browser("org.mozilla.firefox"),
        ])
        #expect(state.rows.map(\.endsGroup) == [false, false, true, false, false, false, false, false, false])
    }

    @Test func noMatchStartsWithTheFallback() {
        let state = picker(pending("https://northwind.io/a"))
        #expect(state.rows.first?.action == .target("helium"))
        #expect(state.rows.first?.endsGroup == true)
    }

    @Test func namesDetailsAndColours() {
        let rows = picker(pending("https://jira.acme.io/x", option: true)).rows
        let byAction = Dictionary(uniqueKeysWithValues: rows.map { ($0.action, $0) })
        #expect(byAction[.target("acme")]?.name == "Acme")
        #expect(byAction[.target("acme")]?.detail == "Chrome · Profile 2")
        #expect(byAction[.target("acme")]?.color == 0xFFD93025)
        #expect(byAction[.target("helium")]?.detail == "fallback")
        #expect(byAction[.target("northwind-grid")]?.name == "Northwind Grid")
        #expect(byAction[.target("northwind-grid")]?.detail == "Helium · Profile 2")
        #expect(byAction[.target("northwind")]?.color == nil)
        #expect(byAction[.target("slack")]?.detail == "Slack")
        #expect(byAction[.target("slack")]?.bundleID == slackApp)
        #expect(byAction[.browser("org.mozilla.firefox")]?.name == "Firefox")
        #expect(byAction[.browser("org.mozilla.firefox")]?.detail == nil)
    }

    @Test func headerShowsHostPathAndSource() {
        let state = picker(pending("https://jira.acme.io/browse/AC-142?focus=1#c", option: true))
        #expect(state.host == "jira.acme.io")
        #expect(state.path == "/browse/AC-142")
        #expect(state.sourceBundleID == "com.apple.iCal")
        #expect(state.alert == nil)
    }
}

@Suite struct PickerKeyTests {
    /// Fallback first, then 5 more config targets, 12 extras and 3 discovered browsers: 21 targets on 3 pages.
    private func paged(_ reason: PickerReason? = nil) -> PickerState {
        var many = config
        for index in 0..<12 { many.targets.append(Target(id: "extra-\(index)", kind: .browser(bundleID: "com.example.b\(index)", profile: nil))) }
        var link = pending("https://northwind.io/a")
        if let reason { link.reason = reason }
        return PickerState(link, config: many, discovery: discovery, appNames: names)
    }

    @Test func everyTargetIsOnExactlyOnePageInOrder() {
        var state = paged()
        #expect(state.rows.count == 21)
        #expect(state.page == 0)
        #expect(state.pageCount == 3)
        var seen: [PickerRow] = []
        for page in 0..<state.pageCount {
            #expect(state.page == page)
            #expect(state.visible.count == (page == 2 ? 3 : 9))
            seen += state.visible
            state.movePage(1)
        }
        #expect(seen == state.rows)
    }

    @Test func exactlyNineTargetsFitOnePage() {
        let state = picker(pending("https://northwind.io/a"))
        #expect(state.rows.count == 9)
        #expect(state.pageCount == 1)
        #expect(state.visible == state.rows)
    }

    @Test func keysCountFromOneOnEachPage() {
        var state = paged()
        #expect(state.row(forKey: 1) == state.rows[0])
        #expect(state.row(forKey: 9) == state.rows[8])
        #expect(state.row(forKey: 10) == nil)
        #expect(state.row(forKey: 0) == nil)
        state.movePage(1)
        #expect(state.row(forKey: 1) == state.rows[9])
        state.movePage(1)
        #expect(state.row(forKey: 3) == state.rows[20])
        #expect(state.row(forKey: 4) == nil)
    }

    @Test func pagesStopAtBothEnds() {
        var state = paged()
        state.moveSelection(4)
        state.movePage(-1)
        #expect(state.page == 0)
        #expect(state.selection == 4)
        state.movePage(100)
        #expect(state.page == 2)
        let last = state
        state.movePage(1)
        #expect(state == last)
    }

    @Test func pageChangeKeepsThePositionOrTheLastRow() {
        var state = paged()
        state.moveSelection(6)
        state.movePage(1)
        #expect(state.selection == 6)
        #expect(state.selected == state.rows[15])
        state.movePage(1)
        #expect(state.selection == 2)
        #expect(state.selected == state.rows[20])
    }

    @Test func upAndDownCrossPages() {
        var state = paged()
        var walked = [state.selected]
        for _ in 1..<state.rows.count {
            state.moveSelection(1)
            walked.append(state.selected)
        }
        #expect(walked == state.rows)
        #expect(state.page == 2)
        for row in state.rows.reversed().dropFirst() {
            state.moveSelection(-1)
            #expect(state.selected == row)
        }
        #expect(state.page == 0)
    }

    @Test func copyIsOnEveryPageAndTakesNoKey() {
        var state = paged(.handoffFailed(["slack"]))
        let targets = Array(state.rows.dropFirst())
        #expect(targets.count == 20)
        #expect(state.pageCount == 3)
        for page in 0..<3 {
            #expect(state.visible.first?.action == .copy)
            #expect(state.visible.count == (page == 2 ? 3 : 10))
            #expect(state.row(forKey: 1) == targets[page * 9])
            // Return keeps copying until the owner picks a target.
            #expect(state.selected?.action == .copy)
            state.movePage(1)
        }
    }

    @Test func upAndDownPassCopyOnlyAtTheTop() {
        var state = paged(.handoffFailed(["slack"]))
        for row in state.rows.dropFirst() {
            state.moveSelection(1)
            #expect(state.selected == row)
        }
        for row in state.rows.reversed().dropFirst() {
            state.moveSelection(-1)
            #expect(state.selected == row)
        }
        #expect(state.selected?.action == .copy)
        #expect(state.page == 0)
    }

    @Test func arrowsFromCopyOnALaterPageGoToTheNeighbours() {
        var state = paged(.handoffFailed(["slack"]))
        state.movePage(1)
        var down = state
        down.moveSelection(1)
        #expect(down.selected == state.rows[10])
        #expect(down.page == 1)
        state.moveSelection(-1)
        #expect(state.selected == state.rows[9])
        #expect(state.page == 0)
    }

    @Test func pointerSelectsWithinThePage() {
        var state = paged()
        state.movePage(2)
        state.select(1)
        #expect(state.selected == state.rows[19])
        state.select(3)
        #expect(state.selected == state.rows[19])
    }

    @Test func selectionClamps() {
        var state = picker(pending("https://northwind.io/a"))
        state.moveSelection(-1)
        #expect(state.selection == 0)
        state.moveSelection(100)
        #expect(state.selection == state.visible.count - 1)
        #expect(state.selected == state.visible.last)
    }
}

@Suite struct PickerStateTests {
    @Test func invalidLinkOffersCopyOnly() {
        let link = pending("https://acme.io/q?a b")
        var state = picker(link)
        #expect(actions(state.rows) == [.copy])
        #expect(state.alert == "This link has a space or a control character in it, so Wend will not hand it to an app.")
        #expect(state.host == "https://acme.io/q?a b")
        #expect(state.path == nil)
        #expect(state.row(forKey: 1) == nil)
        #expect(state.selected?.action == .copy)
        #expect(state.pageCount == 1)
        state.movePage(1)
        state.moveSelection(1)
        #expect(state.page == 0)
        #expect(state.selected?.action == .copy)
    }

    @Test func failedHandoffPutsCopyFirstAndDropsTheFailedTargets() {
        let state = picker(pending("https://jira.acme.io/x", option: true), failed: ["slack", "helium"])
        #expect(state.alert == "Slack and Helium did not open it. Pick another or copy it.")
        #expect(state.rows.first?.action == .copy)
        #expect(!state.rows.contains { $0.action == .target("slack") || $0.action == .target("helium") })
        #expect(state.row(forKey: 1)?.action == .target("acme"))
        #expect(state.selected?.action == .copy)
    }

    @Test func failedDiscoveredBrowserIsNamedAndRemoved() {
        let id = config.addingPickedBrowser("org.mozilla.firefox").id
        let state = picker(pending("https://example.com", option: true), failed: [id, "helium"])
        #expect(state.alert == "Firefox and Helium did not open it. Pick another or copy it.")
        #expect(!actions(state.rows).contains(.browser("org.mozilla.firefox")))
    }

    @Test func failedListReadsNaturally() {
        let link = pending("https://jira.acme.io/x", option: true)
        #expect(picker(link, failed: ["acme"]).alert == "Acme did not open it. Pick another or copy it.")
        #expect(picker(link, failed: ["acme", "kate", "helium"]).alert == "Acme, Kate and Helium did not open it. Pick another or copy it.")
    }

    @Test func uncertainHandoffKeepsItsTargetToTryAgain() {
        var link = pending("https://jira.acme.io/x", option: true)
        link.reason = .handoffUncertain("northwind", failed: [])
        let state = PickerState(link, config: config, discovery: discovery, appNames: names)
        #expect(state.alert == "Northwind may have opened it. Check there before you open it again.")
        // Return on the first row copies, so it cannot open the link twice by accident.
        #expect(state.selected?.action == .copy)
        #expect(state.row(forKey: 1)?.action == .target("northwind"))
        #expect(state.row(forKey: 2)?.action == .target("acme"))
        #expect(actions(state.rows).filter { $0 == .target("northwind") }.count == 1)
    }

    @Test func uncertainHandoffAfterAFailureNamesBoth() {
        var link = pending("https://jira.acme.io/x", option: true)
        link.reason = .handoffUncertain("acme", failed: ["slack"])
        let state = PickerState(link, config: config, discovery: discovery, appNames: names)
        #expect(state.alert == "Slack did not open it. Acme may have opened it. Check there before you open it again.")
        #expect(!actions(state.rows).contains(.target("slack")))
    }

    @Test func uncertainTargetShowsUnderItsOwnNameEvenWhenHidden() throws {
        let styled = try config.merging(UISettings(profiles: [
            UIProfile(id: "acme", name: "Acme Work", bundleID: chrome, directory: "Profile 2", visible: false),
        ]))
        var link = pending("https://jira.acme.io/x", option: true)
        #expect(!actions(PickerState(link, config: styled, discovery: discovery, appNames: names).rows).contains(.target("acme")))
        link.reason = .handoffUncertain("acme", failed: [])
        let state = PickerState(link, config: styled, discovery: discovery, appNames: names)
        #expect(state.row(forKey: 1)?.name == "Acme Work")
        #expect(state.alert == "Acme Work may have opened it. Check there before you open it again.")
    }

    @Test func ruleSnippetForATarget() {
        let state = picker(pending("https://jira.acme.io/x", option: true))
        #expect(state.ruleSnippet(for: state.rows[0]) == "{ name: \"jira.acme.io\", host: \"jira.acme.io\", open: \"acme\" },")
    }

    @Test func ruleSnippetForADiscoveredBrowserAddsTheTarget() {
        let state = picker(pending("https://jira.acme.io/x", option: true))
        let firefox = state.rows.first { $0.action == .browser("org.mozilla.firefox") }!
        #expect(state.ruleSnippet(for: firefox) == """
            // targets: { id: "firefox", browser: "org.mozilla.firefox" },
            { name: "jira.acme.io", host: "jira.acme.io", open: "firefox" },
            """)
    }

    @Test func noSnippetWithoutALink() {
        let state = picker(pending("https://acme.io/q?a b"))
        #expect(state.ruleSnippet(for: state.rows[0]) == nil)
    }
}

@Suite struct ReopenSlotTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func keptForTenMinutes() {
        var slot = ReopenSlot()
        let link = pending("https://northwind.io/a")
        slot.keep(link, at: start)
        #expect(slot.link(at: start.addingTimeInterval(599)) == link)
        #expect(slot.link(at: start.addingTimeInterval(600)) == nil)
    }

    @Test func nextLinkReplacesIt() {
        var slot = ReopenSlot()
        slot.keep(pending("https://northwind.io/a"), at: start)
        slot.linkArrived()
        #expect(slot.link(at: start) == nil)
    }

    @Test func takingEmptiesIt() {
        var slot = ReopenSlot()
        let link = pending("https://northwind.io/a")
        slot.keep(link, at: start)
        #expect(slot.take(at: start.addingTimeInterval(10)) == link)
        #expect(slot.link(at: start.addingTimeInterval(10)) == nil)
        slot.keep(link, at: start)
        #expect(slot.take(at: start.addingTimeInterval(601)) == nil)
    }
}

/// Gate 2: the config can change between the decision and the picker.
@Suite struct PickerReloadTests {
    @Test func staleRuleIndexesAfterAReloadDoNotCrash() {
        let link = pending("https://jira.acme.io/x", option: true)
        var reloaded = config
        reloaded.rules = [Rule(name: "Other", host: ["northwind.io"], open: .target("kate"))]
        let state = PickerState(link, config: reloaded, discovery: discovery, appNames: names)
        #expect(state.rows.first?.action == .target("helium"))
        #expect(state.config == reloaded)
    }

    @Test func aReorderedRuleIsNotTakenForTheOldOne() {
        let link = pending("https://jira.acme.io/x", option: true)
        var reloaded = config
        reloaded.rules = [Rule(name: "Kate", host: ["*.acme.io"], open: .target("kate")),
                          Rule(name: "Unrelated", host: ["*.acme.io"], open: .target("northwind"))]
        let state = PickerState(link, config: reloaded, discovery: discovery, appNames: names)
        #expect(state.rows.first?.action == .target("helium"))
    }

    @Test func pickedBrowserNeverCollidesWithATarget() {
        var colliding = config
        colliding.targets.append(Target(id: chrome, kind: .browser(bundleID: chrome, profile: "Profile 3")))
        let (withBrowser, id) = colliding.addingPickedBrowser(chrome)
        #expect(id != chrome)
        #expect(withBrowser.target(id)?.kind == .browser(bundleID: chrome, profile: nil))
        #expect(withBrowser.target(chrome)?.kind == .browser(bundleID: chrome, profile: "Profile 3"))
        let (plain, plainID) = config.addingPickedBrowser("org.mozilla.firefox")
        #expect(plain.target(plainID)?.kind == .browser(bundleID: "org.mozilla.firefox", profile: nil))
    }
}
