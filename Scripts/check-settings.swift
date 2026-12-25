import AppKit
import SwiftUI
import WendCore

/// Render without registering a URL handler, launching an app or touching the user's configuration.
@main
struct SettingsCheck {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(url: root.appendingPathComponent("wend.json5"))
        store.reload()
        let report = DiscoveryReport(browsers: [
            InstalledBrowser(bundleID: "com.google.Chrome", name: "Chrome", profiles: [
                BrowserProfile(directory: "Default", name: "Personal", color: 0xFF995BDD),
                BrowserProfile(directory: "Profile 2", name: "Acme", color: 0xFF3879EF)
            ]),
            InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: nil)
        ])
        let model = SettingsModel(store: store)
        model.refresh(report)
        guard model.settings.profiles.contains(where: { $0.id == model.fallbackSelection }) else {
            print("Setup and General must agree on a discovered fallback")
            exit(1)
        }
        try capture(SetupView(model: model, finish: {}), name: "setup", width: 460, height: 466)
        // macOS denies Chrome's Local State: setup and Browsers say so (SPEC §6.1).
        let denied = SettingsModel(store: store)
        denied.refresh(DiscoveryReport(browsers: [
            InstalledBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", profiles: nil),
            InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", profiles: nil)
        ], problems: ["Google Chrome profiles: Local State cannot be read (Operation not permitted)"]))
        precondition(denied.discovery.profileProblems.count == 1)
        try capture(SetupView(model: denied, finish: {}), name: "setup-denied", width: 460, height: 428)
        denied.section = 1
        try capture(SettingsView(model: denied), name: "settings-denied", width: 740, height: 520)
        var settings = model.settings
        let target = settings.profiles.first { $0.name == "Acme" }!
        settings.fallback = settings.profiles.last!.id
        settings.ask = true
        settings.rules = [UIRule(host: "github.com", target: target.id, folder: "/acme")]
        for swatch in SettingsProfileEditor.palette {
            settings.profiles[0].color = swatch.argb
            _ = try Config.withoutFile(previousBrowser: nil).merging(settings)
        }
        guard model.save(settings, complete: true) else { throw ConfigError([model.error ?? "Settings save failed"]) }
        guard case .ask(let link) = decide("https://github.com/acme/design", LinkContext(source: nil, option: true),
            model.config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else { fatalError("Expected picker") }
        var picker = PickerState(link, config: model.config, discovery: report, appNames: ["com.google.Chrome": "Chrome"])
        let icons = IconCache()
        let actions = PickerView.Actions(rule: { _ in }, scope: { _ in }, back: {})
        for frame in ["picker", "selected", "scope"] {
            if frame == "selected" { picker.select(picker.visible.firstIndex { $0.name == "Acme" }!) }
            if frame == "scope" { precondition(picker.beginRule()) }
            let content = PickerView(state: picker, waiting: 0, icons: icons, actions: actions)
            try capture(content, name: frame, width: PickerView.width, height: NSHostingView(rootView: content).fittingSize.height)
        }
        var unconfirmed = link
        unconfirmed.reason = .handoffUncertain(target.id, failed: [])
        let asking = PickerView(state: PickerState(unconfirmed, config: model.config, discovery: report, appNames: [:]),
                                waiting: 0, icons: icons, actions: actions)
        try capture(asking, name: "uncertain", width: PickerView.width, height: NSHostingView(rootView: asking).fittingSize.height)
        let rule = UIRule(host: "acme.io", target: target.id)
        precondition(model.remember(rule, profile: target))
        precondition(model.remember(rule, profile: target))
        precondition(model.config.rules.count == 2)
        precondition(!FileManager.default.fileExists(atPath: store.url.path))
        let reopened = ConfigStore(url: store.url)
        reopened.reload()
        precondition(reopened.uiSettings.rules == model.settings.rules)
        precondition(reopened.active(previousBrowser: nil).fallback == model.config.fallback)
        let editor = SettingsProfileEditor(profile: target, tint: model.config.profileTint(target.id),
            browserColor: model.browserColor(target), icons: icons, detail: "Chrome · Profile 2",
            save: { _, _ in nil }, done: {})
        let ruleEditor = SettingsRuleEditor(model: model, icons: icons,
            editing: SettingsRuleEditing(index: 0, rule: settings.rules[0]), sources: [], commit: { _ in true }, done: {})
        try capture(editor, name: "profile-editor", width: 400, height: NSHostingView(rootView: editor).fittingSize.height)
        try capture(ruleEditor, name: "rule-editor", width: 460, height: NSHostingView(rootView: ruleEditor).fittingSize.height)
        for index in 0..<4 {
            model.section = index
            try capture(SettingsView(model: model), name: "settings-\(index)", width: 740, height: 520)
        }
        print("Setup, settings, save, reopen and duplicate checks passed")
    }

    @MainActor static func capture(_ content: some View, name: String, width: CGFloat, height: CGFloat) throws {
        let view = NSHostingView(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.setContentSize(NSSize(width: width, height: height))
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No bitmap") }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: "build/\(name)-\(theme).png")
            try rep.representation(using: .png, properties: [:])!.write(to: url)
        }
    }
}
