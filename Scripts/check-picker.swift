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
        // The app has a main menu since Settings; its ⌘ keys must not fire while a link waits.
        let quit = QuitProbe()
        let bar = NSMenu()
        let menu = NSMenu(title: "Wend")
        bar.addItem(withTitle: "Wend", action: nil, keyEquivalent: "").submenu = menu
        menu.addItem(withTitle: "Quit Wend", action: #selector(QuitProbe.fire), keyEquivalent: "q").target = quit
        app.mainMenu = bar
        let commandQ = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "q", charactersIgnoringModifiers: "q",
            isARepeat: false, keyCode: 12)!
        precondition(bar.performKeyEquivalent(with: commandQ) && quit.fired, "the probe menu does not see ⌘Q")
        quit.fired = false
        if !panel.performKeyEquivalent(with: commandQ) { _ = bar.performKeyEquivalent(with: commandQ) }
        guard !quit.fired, panel.isVisible else {
            print("⌘Q reached the main menu while a link waited")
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

        var attempts = 0
        picker.onSaveRule = { rule, _ in
            precondition(rule.folder == "/second" && rule.host == "example.com")
            attempts += 1
            return attempts == 2
        }
        picker.reopenLast()
        let commandR = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "r",
            isARepeat: false, keyCode: 15)!
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        // A Cyrillic layout: "r" with ⌘ held, "к" without it. If ⌘R did nothing, 1 would open the link.
        let cyrillicR = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "к",
            isARepeat: false, keyCode: 15)!
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        precondition(panel.performKeyEquivalent(with: cyrillicR))
        panel.sendEvent(key)
        guard attempts == 0, panel.isVisible, chosen == [link.text] else {
            print("⌘R did nothing on a Cyrillic layout")
            exit(1)
        }
        // Out of the folder confirmation, then out of the draft.
        panel.sendEvent(escape)
        panel.sendEvent(escape)
        precondition(panel.isVisible)
        precondition(panel.performKeyEquivalent(with: commandR))
        panel.sendEvent(key)
        precondition(attempts == 0 && panel.isVisible)
        panel.sendEvent(enter)
        precondition(attempts == 1 && panel.isVisible && chosen == [link.text])
        panel.sendEvent(enter)
        precondition(attempts == 2 && !panel.isVisible && chosen == [link.text, second.text])
    }
}

@MainActor final class QuitProbe: NSObject {
    var fired = false
    @objc func fire() { fired = true }
}
