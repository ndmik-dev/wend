import AppKit
import os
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
        let route = decide(received, processes, lastActiveApp: tracker.lastActive, config, environment)
        log.info("\(route.logLine, privacy: .public)")
    }
}
