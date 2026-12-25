import Foundation
import Testing
@testable import WendCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    return try Data(contentsOf: url)
}

private func temporaryPaths() throws -> Paths {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("wend-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return Paths(home: home)
}

private func put(_ data: Data, _ relative: String, _ paths: Paths) throws {
    let url = paths.applicationSupport.appendingPathComponent(relative)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

@Suite struct LocalStateTests {
    @Test func profilesInOrderWithNamesAndColours() throws {
        let profiles = try ChromiumLocalState.profiles(from: fixture("chrome-local-state.json"))
        #expect(profiles == [
            BrowserProfile(directory: "Default", name: "Kate", color: -12285185),
            BrowserProfile(directory: "Profile 2", name: "Acme", color: nil),
            BrowserProfile(directory: "Profile 3", name: "Northwind", color: -16777216),
            BrowserProfile(directory: "Profile 4", name: "Profile 4", color: nil),
            BrowserProfile(directory: "Profile 10", name: "Profile 10", color: 4280391411),
        ])
    }

    @Test(arguments: ["{}", #"{ "profile": {} }"#, #"{ "profile": { "info_cache": {} } }"#])
    func noProfiles(text: String) throws {
        #expect(try ChromiumLocalState.profiles(from: Data(text.utf8)).isEmpty)
    }

    @Test func truncatedIsAnError() throws {
        let data = try fixture("chrome-local-state.json")
        #expect(throws: DiscoveryError.self) { try ChromiumLocalState.profiles(from: data.prefix(data.count / 2)) }
    }

    @Test func wrongShapeIsAnError() {
        #expect(throws: DiscoveryError.self) { try ChromiumLocalState.profiles(from: Data(#"{ "profile": { "info_cache": [] } }"#.utf8)) }
        #expect(throws: DiscoveryError.self) { try ChromiumLocalState.profiles(from: Data(#"{ "profile": { "info_cache": { "Default": { "name": 3 } } } }"#.utf8)) }
    }
}

@Suite struct SlackRootStateTests {
    @Test func workspacesFromTheObject() throws {
        let workspaces = try SlackRootState.workspaces(from: fixture("slack-root-state.json"))
        #expect(workspaces == [
            SlackWorkspace(domain: "acme", id: "T0ACME0001"),
            SlackWorkspace(domain: "northwind-team", id: "T0NORTHWND"),
        ])
    }

    @Test func arrayFormAlsoReads() throws {
        let text = #"{ "workspaces": [{ "domain": "acme", "id": "T0ACME0001" }] }"#
        #expect(try SlackRootState.workspaces(from: Data(text.utf8)) == [SlackWorkspace(domain: "acme", id: "T0ACME0001")])
    }

    @Test func missingWorkspacesIsEmpty() throws {
        #expect(try SlackRootState.workspaces(from: Data("{}".utf8)).isEmpty)
    }

    @Test func truncatedIsAnError() throws {
        let data = try fixture("slack-root-state.json")
        #expect(throws: DiscoveryError.self) { try SlackRootState.workspaces(from: data.prefix(40)) }
    }
}

private struct FakeLookup: BrowserLookup {
    var urls: [URL]
    var bundles: [String: (String, String)]

    func httpsHandlers() -> [URL] { urls }
    func bundle(at url: URL) -> (bundleID: String, name: String)? { bundles[url.path].map { (bundleID: $0.0, name: $0.1) } }
}

@Suite struct BrowserListTests {
    private let lookup = FakeLookup(
        urls: [
            "/Volumes/Chrome Installer/Google Chrome.app", "/Users/kate/Applications/Google Chrome.app",
            "/Applications/Google Chrome.app", "/Applications/Helium.app", "/Applications/Wend.app",
            "/Users/kate/Library/Caches/ms-playwright/chromium-1/Chromium.app",
            "/private/var/folders/xx/T/AppTranslocation/ABC/d/Orion.app", "/Applications/Zen.app",
            "/Users/kate/Applications/Orion.app", "/Applications/Unknown.app",
        ].map { URL(fileURLWithPath: $0) },
        bundles: [
            "/Volumes/Chrome Installer/Google Chrome.app": ("com.google.Chrome", "Google Chrome"),
            "/Users/kate/Applications/Google Chrome.app": ("com.google.Chrome", "Google Chrome"),
            "/Applications/Google Chrome.app": ("com.google.Chrome", "Google Chrome"),
            "/Applications/Helium.app": ("net.imput.helium", "Helium"),
            "/Applications/Wend.app": ("dev.ndmik.wend", "Wend"),
            "/Users/kate/Library/Caches/ms-playwright/chromium-1/Chromium.app": ("org.chromium.Chromium", "Chromium"),
            "/private/var/folders/xx/T/AppTranslocation/ABC/d/Orion.app": ("com.kagi.kagimacOS", "Orion"),
            "/Applications/Zen.app": ("app.zen-browser.zen", "Zen"),
            "/Users/kate/Applications/Orion.app": ("com.kagi.kagimacOS", "Orion"),
        ])

    @Test func filteredAndDeduplicated() throws {
        let browsers = installedBrowsers(lookup)
        #expect(browsers.map(\.bundleID) == ["com.google.Chrome", "net.imput.helium", "app.zen-browser.zen", "com.kagi.kagimacOS"])
        #expect(browsers.map(\.path) == ["/Applications/Google Chrome.app", "/Applications/Helium.app", "/Applications/Zen.app",
                                         "/Users/kate/Applications/Orion.app"])
    }

    @Test func discoveryReadsProfilesAndSlack() throws {
        let paths = try temporaryPaths()
        try put(fixture("chrome-local-state.json"), "Google/Chrome/Local State", paths)
        try put(Data(#"{ "profile": { "info_cache": { "Default": { "name": "Person 1" } } } }"#.utf8), "net.imput.helium/Local State", paths)
        try put(fixture("slack-root-state.json"), "Slack/storage/root-state.json", paths)
        let report = Discovery.run(paths, lookup)
        #expect(report.browsers.first { $0.bundleID == "com.google.Chrome" }?.profiles?.count == 5)
        #expect(report.browsers.first { $0.bundleID == "net.imput.helium" }?.profiles?.map(\.name) == ["Person 1"])
        #expect(report.browsers.first { $0.bundleID == "app.zen-browser.zen" }?.profiles == nil)
        #expect(report.slackWorkspaces.count == 2)
        #expect(report.problems.isEmpty)
    }

    @Test func missingFilesDegradeAndSaySo() throws {
        let report = Discovery.run(try temporaryPaths(), lookup)
        #expect(report.browsers.count == 4)
        #expect(report.browsers.allSatisfy { $0.profiles == nil })
        #expect(report.slackWorkspaces.isEmpty)
        #expect(report.problems == [
            "Google Chrome profiles: Local State not found",
            "Helium profiles: Local State not found",
            "Slack workspaces: root-state.json not found",
        ])
    }

    @Test func profileProblemsSayWhatToDo() {
        func report(_ reason: String) -> DiscoveryReport {
            DiscoveryReport(browsers: [
                InstalledBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", profiles: nil),
                InstalledBrowser(bundleID: "net.imput.helium", name: "Helium", profiles: [BrowserProfile(directory: "Default", name: "Kate")]),
                InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: nil),
            ], problems: ["Google Chrome profiles: Local State \(reason)", "Slack workspaces: root-state.json not found"])
        }
        let denied = report("cannot be read (Operation not permitted)").profileProblems
        #expect(denied.map(\.text) == ["Google Chrome profiles: Local State cannot be read (Operation not permitted)"])
        #expect(denied.map(\.advice) == ["Write its profiles in wend.json5 by hand, or give Wend Full Disk Access in System Settings."])
        #expect(report("not found").profileProblems.map(\.advice) == ["Open Google Chrome once, then open Settings again."])
        #expect(report("is not valid JSON").profileProblems.map(\.advice) == ["Write its profiles in wend.json5 by hand."])
        #expect(DiscoveryReport(browsers: report("").browsers).profileProblems.isEmpty)
    }

    @Test func unreadableTruncatedAndHugeFiles() throws {
        let paths = try temporaryPaths()
        try put(Data("{ \"profile\": {".utf8), "Google/Chrome/Local State", paths)
        try put(Data(count: Discovery.maxSize + 1), "net.imput.helium/Local State", paths)
        try put(Data("{}".utf8), "Slack/storage/root-state.json", paths)
        let slack = paths.applicationSupport.appendingPathComponent("Slack/storage/root-state.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: slack.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: slack.path) }
        let report = Discovery.run(paths, lookup)
        #expect(report.problems.count == 3)
        #expect(report.problems[0].hasPrefix("Google Chrome profiles: Local State is not valid JSON"))
        #expect(report.problems[1] == "Helium profiles: Local State is larger than 8 MB")
        #expect(report.problems[2].hasPrefix("Slack workspaces: root-state.json cannot be read"))
    }
}
