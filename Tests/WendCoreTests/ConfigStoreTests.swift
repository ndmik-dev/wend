import Foundation
import Testing
@testable import WendCore

private let valid = """
    { version: 1, fallback: "helium", targets: [{ id: "helium", browser: "net.imput.helium" }] }
    """
private let validTwo = """
    { version: 1, fallback: "chrome", targets: [{ id: "chrome", browser: "com.google.Chrome" }] }
    """

private func temporaryPaths() throws -> Paths {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("wend-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return Paths(home: home)
}

private func write(_ text: String, _ paths: Paths) throws {
    try FileManager.default.createDirectory(at: paths.config.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: paths.config)
}

@Suite struct ConfigStoreTests {
    @Test func pathsUnderHome() {
        let paths = Paths(home: URL(fileURLWithPath: "/Users/kate"))
        #expect(paths.config.path == "/Users/kate/.config/wend/wend.json5")
        #expect(paths.applicationSupport.path == "/Users/kate/Library/Application Support")
    }

    @Test func noFile() throws {
        let store = ConfigStore(url: try temporaryPaths().config)
        #expect(store.reload() == .missing)
        #expect(store.error == nil)
        let config = store.active(previousBrowser: "com.google.Chrome")
        #expect(config.unmatched == .ask)
        #expect(config.fallbackTarget?.kind == .browser(bundleID: "com.google.Chrome", profile: nil))
        #expect(config.rules.isEmpty)
    }

    @Test func noFileAndNoPreviousBrowserUsesSafari() throws {
        let store = ConfigStore(url: try temporaryPaths().config)
        store.reload()
        #expect(store.active(previousBrowser: nil).fallbackTarget?.kind == .browser(bundleID: "com.apple.Safari", profile: nil))
    }

    @Test func noFilePreviousBrowserNeverWend() throws {
        let store = ConfigStore(url: try temporaryPaths().config)
        store.reload()
        #expect(store.active(previousBrowser: "dev.ndmik.wend").fallbackTarget?.kind == .browser(bundleID: "com.apple.Safari", profile: nil))
    }

    @Test func loadsValidFile() throws {
        let paths = try temporaryPaths()
        try write(valid, paths)
        let store = ConfigStore(url: paths.config)
        guard case .loaded(let config) = store.reload() else { Issue.record("not loaded"); return }
        #expect(config.fallback == "helium")
        #expect(store.active(previousBrowser: nil).fallback == "helium")
    }

    @Test func invalidKeepsLastGood() throws {
        let paths = try temporaryPaths()
        try write(valid, paths)
        let store = ConfigStore(url: paths.config)
        store.reload()
        try write("{ version: 1, fallback: ", paths)
        guard case .invalid(let error, let lastGood) = store.reload() else { Issue.record("not invalid"); return }
        #expect(error.messages.first?.hasPrefix("syntax:") == true)
        #expect(lastGood?.fallback == "helium")
        #expect(store.error == error)
        #expect(store.active(previousBrowser: "com.google.Chrome").fallback == "helium")
    }

    @Test func invalidWithoutLastGoodFallsBackToNoFileBehaviour() throws {
        let paths = try temporaryPaths()
        try write("{}", paths)
        let store = ConfigStore(url: paths.config)
        guard case .invalid(_, nil) = store.reload() else { Issue.record("expected invalid without last good"); return }
        #expect(store.active(previousBrowser: "com.google.Chrome").fallbackTarget?.kind == .browser(bundleID: "com.google.Chrome", profile: nil))
    }

    @Test func validAgainClearsError() throws {
        let paths = try temporaryPaths()
        try write(valid, paths)
        let store = ConfigStore(url: paths.config)
        store.reload()
        try write("nonsense", paths)
        store.reload()
        try write(validTwo, paths)
        guard case .loaded(let config) = store.reload() else { Issue.record("not loaded"); return }
        #expect(config.fallback == "chrome")
        #expect(store.error == nil)
    }

    @Test func unreadableFileIsAnError() throws {
        let paths = try temporaryPaths()
        try FileManager.default.createDirectory(at: paths.config, withIntermediateDirectories: true)
        let store = ConfigStore(url: paths.config)
        guard case .invalid(let error, nil) = store.reload() else { Issue.record("expected invalid"); return }
        #expect(error.messages.first?.hasPrefix("cannot read") == true)
    }

    @Test func hugeFileIsRejected() throws {
        let paths = try temporaryPaths()
        try write("// " + String(repeating: "x", count: ConfigStore.maxSize) + "\n" + valid, paths)
        guard case .invalid(let error, nil) = ConfigStore(url: paths.config).reload() else { Issue.record("expected invalid"); return }
        #expect(error.messages.first?.contains("larger than") == true)
    }
}

@Suite struct StarterConfigTests {
    private let chrome = InstalledBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", profiles: [
        BrowserProfile(directory: "Default", name: "Kate"),
        BrowserProfile(directory: "Profile 2", name: "Acme \"work\""),
        BrowserProfile(directory: "Profile 3", name: "Acme work"),
    ])
    private let helium = InstalledBrowser(bundleID: "net.imput.helium", name: "Helium", profiles: [
        BrowserProfile(directory: "Default", name: "Person 1"),
    ])
    private let wend = InstalledBrowser(bundleID: "dev.ndmik.wend", name: "Wend", profiles: [])

    @Test func starterIsValidAndUsesPreviousDefault() throws {
        let text = StarterConfig.text(browsers: [chrome, helium, wend], previousDefault: "net.imput.helium")
        let config = try Config.parse(Data(text.utf8))
        #expect(config.fallbackTarget?.kind == .browser(bundleID: "net.imput.helium", profile: nil))
        #expect(config.unmatched == .ask)
        #expect(config.rules.isEmpty)
        #expect(!config.targets.contains { $0.bundleID == "dev.ndmik.wend" })
    }

    @Test func profilesBecomeTargetsWithUniqueIds() throws {
        let config = try Config.parse(Data(StarterConfig.text(browsers: [chrome, helium], previousDefault: nil).utf8))
        #expect(config.targets.map(\.id) == ["google-chrome", "google-chrome-kate", "google-chrome-acme-work",
                                             "google-chrome-acme-work-2", "helium"])
        #expect(config.targets[2].kind == .browser(bundleID: "com.google.Chrome", profile: "Profile 2"))
        #expect(config.fallback == "google-chrome")
    }

    @Test func noBrowsersFallsBackToSafari() throws {
        let config = try Config.parse(Data(StarterConfig.text(browsers: [wend], previousDefault: "dev.ndmik.wend").utf8))
        #expect(config.targets.map(\.id) == ["safari"])
        #expect(config.fallback == "safari")
    }

    @Test func writeNeverOverwrites() throws {
        let paths = try temporaryPaths()
        try StarterConfig.write("first", to: paths.config)
        #expect(throws: (any Error).self) { try StarterConfig.write("second", to: paths.config) }
        #expect(try String(contentsOf: paths.config, encoding: .utf8) == "first")
    }
}
