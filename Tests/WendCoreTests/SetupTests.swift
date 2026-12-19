import Foundation
import Testing
@testable import WendCore

@Suite struct SetupTests {
    let chrome = "com.google.Chrome"
    let safari = "com.apple.Safari"

    @Test func setupDoesNotInterruptExistingUsers() {
        #expect(Setup.shouldPresent(completed: false, hasConfig: false, previous: nil, isDefault: false))
        #expect(!Setup.shouldPresent(completed: true, hasConfig: false, previous: nil, isDefault: false))
        #expect(!Setup.shouldPresent(completed: false, hasConfig: true, previous: nil, isDefault: false))
        #expect(!Setup.shouldPresent(completed: false, hasConfig: false, previous: safari, isDefault: false))
        #expect(!Setup.shouldPresent(completed: false, hasConfig: false, previous: nil, isDefault: true))
    }

    @Test func discoveryPreservesCustomNamesAndHiddenRows() {
        let config = Config(fallback: "kate", targets: [
            Target(id: "kate", kind: .browser(bundleID: chrome, profile: "Default")),
            Target(id: "chat", kind: .app(bundleID: "com.example.chat", rewrite: nil))
        ])
        let saved = UIProfile(id: "kate", name: "Personal", bundleID: chrome, directory: "Default", visible: false)
        let browsers = [InstalledBrowser(bundleID: chrome, name: "Chrome", profiles: [
            BrowserProfile(directory: "Default", name: "Kate", color: nil),
            BrowserProfile(directory: "Profile 2", name: "Acme", color: 123)
        ])]
        let result = Setup.profiles(saved: [saved], manual: config, browsers: browsers)
        #expect(result.first == saved)
        #expect(result.count == 3)
        #expect(result.last?.color == 123)
        #expect(Set(result.map(\.id)).count == 3)
        #expect(Setup.profiles(saved: result, manual: config, browsers: browsers) == result)
    }

    @Test func signedChromiumColorsAreStoredAsUnsignedARGB() {
        let browsers = [InstalledBrowser(bundleID: chrome, name: "Chrome", profiles: [
            BrowserProfile(directory: "Default", name: "Kate", color: -1)
        ])]
        let profiles = Setup.profiles(saved: [], manual: nil, browsers: browsers)
        #expect(profiles.last?.color == 0xFFFF_FFFF)
    }

    @Test func missingBrowserStillHasFallback() {
        let profiles = Setup.profiles(saved: [], manual: nil, browsers: [])
        #expect(profiles.first?.bundleID == safari)
    }

    @Test func recentRetainsStableIDWhenDisplayNamesOverlap() {
        var recent = RecentLinks()
        recent.record(try! Link.parse("https://example.com/private?q=x").get(), target: "Kate", targetID: "kate-2")
        #expect(recent.entries.first?.targetID == "kate-2")
        #expect(!String(describing: recent).contains("private"))
    }
}

@Test(arguments: ["safari", "ask"])
func generatedRuleNamesDoNotExposeFolderInLogs(_ target: String) {
    let rule = UIRule(host: "example.com", target: target, folder: "/sensitive")
    let config = Config(fallback: "safari", targets: [], rules: [rule.rule], uiSettings: UISettings(rules: [rule]))
    let route = decide("https://example.com/sensitive/item", LinkContext(), config,
                       RoutingEnvironment(slackTeams: [:], profiles: [:]))
    #expect(!route.logLine.contains("sensitive"))
    #expect(route.logLine.contains("example.com"))
}

@Suite struct SettingsSafetyTests {
    @Test func cannotWriteThroughSettingsSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("other.json5")
        let original = UISettings().encoded()
        try original.write(to: outside)
        let store = ConfigStore(url: root.appendingPathComponent("wend.json5"))
        try FileManager.default.createSymbolicLink(at: try #require(store.uiURL), withDestinationURL: outside)
        store.reload()
        #expect(throws: (any Error).self) { try store.saveUI(UISettings(ask: true), replacing: UISettings()) }
        #expect(try Data(contentsOf: outside) == original)
    }

    @Test func oversizedSaveDoesNotInvalidateNextLaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(url: root.appendingPathComponent("wend.json5"))
        store.reload()
        let profile = UIProfile(id: "big", name: String(repeating: "a", count: ConfigStore.maxSize), bundleID: "com.apple.Safari")
        #expect(throws: (any Error).self) { try store.saveUI(UISettings(profiles: [profile]), replacing: UISettings()) }
        #expect(store.reload() == .missing)
    }
}
