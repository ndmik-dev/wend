import AppKit
import WendCore

@main
struct PickerCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        let picker = PickerController()
        let config = Config(fallback: "safari", targets: [
            Target(id: "safari", kind: .browser(bundleID: "com.apple.Safari", profile: nil))
        ], rules: [])
        guard case .ask(let link) = decide("https://example.com", LinkContext(source: nil, option: true),
            config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else { fatalError() }
        picker.makeState = { PickerState($0, config: config,
            discovery: DiscoveryReport(browsers: [], slackWorkspaces: [], problems: []), appNames: [:]) }
        picker.add(link)
        let panel = app.windows.first { $0 is NSPanel && $0.isVisible }!
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: panel)
        guard panel.isVisible, picker.reopen.link(at: Date()) == nil else {
            print("Focus loss dismissed the link")
            exit(1)
        }
        guard case .ask(let second) = decide("https://example.com/second", LinkContext(source: nil, option: true),
            config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else { fatalError() }
        picker.add(second)
        var chosen: [String] = []
        picker.onChoose = { pending, _, _ in chosen.append(pending.text) }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "1", charactersIgnoringModifiers: "1",
            isARepeat: false, keyCode: 18)!
        panel.sendEvent(key)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: panel)
        precondition(panel.isVisible && chosen == [link.text] && picker.reopen.link(at: Date()) == nil)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        app.sendEvent(click)
        precondition(!panel.isVisible && picker.reopen.link(at: Date())?.text == second.text)
    }
}
