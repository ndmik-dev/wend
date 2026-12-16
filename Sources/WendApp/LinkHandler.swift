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
    private let runner = HandoffRunner(launcher: SystemLauncher())
    /// The handoff of the previous link; each one waits for it, so links open in arrival order.
    private var previous: Task<Void, Never>?

    init(store: ConfigStore) {
        self.store = store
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
        environment = RoutingEnvironment(config: config, discovery: discovery)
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
        let route = decide(received, processes, lastActiveApp: tracker.lastActive, config, environment)
        log.info("\(route.logLine, privacy: .public)")
        if case .handoff(let link, let target, _) = route { deliver(link, to: target, config) }
    }

    private func deliver(_ link: Link, to target: String, _ config: Config) {
        let before = previous
        let environment = environment
        previous = Task {
            await before?.value
            let delivery = await runner.deliver(link, to: target, config, environment)
            for line in delivery.logLines(link) { log.info("\(line, privacy: .public)") }
            if let notice = delivery.notice { notify(notice) }
            if delivery.result == .needsPicker { log.error("\(link.redacted, privacy: .public) → picker (handoff failed)") }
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
