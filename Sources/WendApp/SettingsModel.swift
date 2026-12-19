import AppKit
import ServiceManagement
import SwiftUI
import WendCore

@MainActor
final class SettingsModel: ObservableObject {
    @Published private(set) var settings = UISettings()
    @Published private(set) var config = Config.withoutFile(previousBrowser: nil)
    @Published private(set) var manual: Config?
    @Published private(set) var discovery = DiscoveryReport()
    @Published private(set) var isDefault = false
    @Published private(set) var login = false
    @Published private(set) var error: String?
    @Published var draft: UIRule?
    @Published var section = 0
    var fallbackSelection: String { settings.fallback ?? config.fallback }
    var onSetup: (() -> Void)?
    var onChange: (() -> Void)?
    private let store: ConfigStore
    private var snapshot = UISettings()

    init(store: ConfigStore) {
        self.store = store
    }

    private static func handler(_ scheme: String) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://example.com")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    func refreshSystem() {
        isDefault = ["http", "https"].allSatisfy { Self.handler($0).map(Wend.isWend) == true }
        login = SMAppService.mainApp.status == .enabled
    }

    func refresh(_ report: DiscoveryReport) {
        refreshSystem()
        discovery = report
        manual = store.manualConfig
        let previous = UserDefaults.standard.string(forKey: Wend.previousBrowserKey) ?? Self.handler("https")
        config = store.active(previousBrowser: previous)
        snapshot = store.uiSettings
        var value = snapshot
        value.profiles = Setup.profiles(saved: value.profiles, manual: manual, browsers: report.browsers)
        if manual == nil, value.fallback == nil {
            value.fallback = value.profiles.first { $0.bundleID == previous && $0.directory == nil }?.id
                ?? value.profiles.first { $0.bundleID == "com.apple.Safari" }?.id ?? value.profiles.first?.id
        }
        settings = value
        error = store.error?.messages.first
    }

    /// `value` is an edit of `settings`. Only the owner's choices are written (`Setup.persisted`), unless
    /// `complete`: Setup shows every profile and the fallback, so all of it is chosen there.
    @discardableResult
    func save(_ value: UISettings, complete: Bool = false) -> Bool {
        let written = complete ? value : Setup.persisted(value, shown: settings, saved: snapshot, manual: manual)
        do {
            try store.saveUI(written, replacing: snapshot)
            refresh(discovery)
            onChange?()
            return true
        } catch is ConfigStore.StaleSettings {
            store.reload()
            refresh(discovery)
            onChange?()
            error = "Settings changed on disk. Review the new values and try again."
            return false
        } catch {
            self.error = (error as? ConfigError)?.messages.first ?? error.localizedDescription
            return false
        }
    }

    func remember(_ rule: UIRule, profile: UIProfile) -> Bool {
        guard let value = settings.remembering(rule, profile: profile, isTarget: config.target(profile.id) != nil) else {
            error = "The selected profile changed. Choose it again."
            return false
        }
        return save(value)
    }

    func setDefault() {
        if let current = Self.handler("https"), !Wend.isWend(current) {
            UserDefaults.standard.set(current, forKey: Wend.previousBrowserKey)
        }
        Task {
            for scheme in ["http", "https"] {
                do {
                    try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
                } catch {
                    self.error = "Could not set Wend as the default for \(scheme.uppercased())."
                }
            }
            refreshSystem()
            if isDefault { error = store.error?.messages.first }
        }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            error = SMAppService.mainApp.status == .requiresApproval
                ? "Approve Wend in System Settings → Login Items." : store.error?.messages.first
        } catch {
            self.error = "Could not change Open at login. \(error.localizedDescription)"
        }
        refreshSystem()
    }

    func runSetup() { onSetup?() }

    /// The file the current error is in, else the manual config.
    var errorInSettingsFile: Bool { error?.hasPrefix(UISettings.fileName) == true }

    func openConfig() {
        let url = errorInSettingsFile ? store.uiURL ?? store.url : store.url
        if FileManager.default.fileExists(atPath: url.path) {
            if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }
}
