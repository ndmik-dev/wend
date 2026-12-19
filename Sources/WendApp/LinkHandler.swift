import AppKit
import os
@preconcurrency import UserNotifications
import WendCore

/// Turns each GURL Apple Event into a route (SPEC §2). Lives on the main thread, so links are handled in
/// arrival order.
@MainActor
final class LinkHandler: NSObject {
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "route")
    private let store: ConfigStore
    private let processes = SystemProcessTable()
    private var tracker = ActiveAppTracker()
    private var environment = RoutingEnvironment(slackTeams: [:], profiles: [:])
    private var discovery = DiscoveryReport()
    let picker = PickerController()
    var recent = RecentLinks()
    var ask = AskEveryTime()
    private var appNames: [String: String] = [:]
    private let runner = HandoffRunner(launcher: SystemLauncher())
    /// The handoff of the previous link; each one waits for it, so links open in arrival order.
    private var previous: Task<Void, Never>?

    init(store: ConfigStore) {
        self.store = store
        super.init()
        picker.makeState = { [unowned self] link in
            PickerState(link, config: config, discovery: discovery, appNames: names(config))
        }
        picker.onChoose = { [unowned self] link, action, config in chosen(link, action, config) }
    }

    /// Installed in `applicationWillFinishLaunching`, so the cold-launch event is not missed (SPEC §3.1).
    func install() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handle(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        UNUserNotificationCenter.current().delegate = self
    }

    func refresh(_ discovery: DiscoveryReport) {
        self.discovery = discovery
        environment = RoutingEnvironment(config: config, discovery: discovery)
    }

    /// Display names of the target apps, for the picker rows.
    private func names(_ config: Config) -> [String: String] {
        for target in config.targets where appNames[target.bundleID] == nil {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) else { continue }
            let bundle = Bundle(url: url)
            appNames[target.bundleID] = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
        }
        return appNames
    }

    private var config: Config {
        store.active(previousBrowser: UserDefaults.standard.string(forKey: Wend.previousBrowserKey))
    }

    @objc private func activated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        tracker.activated(app?.bundleIdentifier)
    }

    @objc private func handle(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
        let pid = senderPID(
            attribute: event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
            auditToken: event.attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data)
        let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue ?? ""
        let received = ReceivedEvent(text: text, senderPID: pid, flags: flags)
        let config = config
        let context = received.context(processes, lastActiveApp: tracker.lastActive)
        var route = decide(text, context, config, environment)
        if ask.isActive(at: Date()) { route = route.askingEveryTime(context) }
        log.info("\(route.logLine, privacy: .public)")
        switch route {
        case .drop: return
        case .ask(let pending):
            picker.linkArrived()
            picker.add(pending)
        case .handoff(let link, let target, let evaluation):
            picker.linkArrived()
            deliver(link, to: target, config, PendingLink(text: link.text, link: link, evaluation: evaluation,
                                                          context: context, reason: .unmatched))
        }
    }

    /// `origin` is what the picker shows if every handoff fails.
    private func deliver(_ link: Link, to target: String, _ config: Config, _ origin: PendingLink) {
        let before = previous
        // Fresh discovery (about 10 ms): a profile deleted since launch must fail before launch, not be
        // recreated empty by Chromium (SPEC §5.2).
        discovery = Discovery.run(.user, WorkspaceLookup())
        let environment = RoutingEnvironment(config: config, discovery: discovery)
        previous = Task {
            await before?.value
            let delivery = await runner.deliver(link, to: target, config, environment)
            for line in delivery.logLines(link) { log.info("\(line, privacy: .public)") }
            if let notice = delivery.notice(naming: { name(of: $0, config) }) { notify(notice) }
            if case .delivered(let id) = delivery.result {
                recent.record(link, target: name(of: id, config), targetID: config.recentTargetID(id))
            }
            if delivery.result == .needsPicker {
                log.error("\(link.redacted, privacy: .public) → picker (handoff failed)")
                var failed = origin
                failed.reason = .handoffFailed(delivery.failedTargets)
                picker.add(failed)
            }
        }
    }

    /// A config target by its display name; a browser picked from discovery by its app name.
    private func name(of id: String, _ config: Config) -> String {
        if let profile = config.uiSettings.profiles.first(where: { $0.id == id }) { return profile.name }
        if config.recentTargetID(id).hasPrefix("picked "), case .browser(let bundleID, nil)? = config.target(id)?.kind {
            return discovery.browsers.first { $0.bundleID == bundleID }?.name ?? bundleID
        }
        return Target.displayName(id)
    }

    /// `config` is the one the picker rows were built from.
    private func chosen(_ pending: PendingLink, _ action: PickerRow.Action, _ config: Config) {
        guard let link = pending.link else { return }
        switch action {
        case .copy:
            return
        case .target(let id):
            log.info("\(link.redacted, privacy: .public) → \(id, privacy: .public) (picker)")
            deliver(link, to: id, config, pending)
        case .browser(let bundleID):
            log.info("\(link.redacted, privacy: .public) → \(bundleID, privacy: .public) (picker)")
            let (withBrowser, id) = config.addingPickedBrowser(bundleID)
            deliver(link, to: id, withBrowser, pending)
        }
    }

    /// Host and target names only (hard rule 4).
    private func notify(_ text: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Wend"
            content.body = text
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}

extension LinkHandler: UNUserNotificationCenterDelegate {
    /// LaunchServices makes Wend active with each link; without this the notice would not show.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}
