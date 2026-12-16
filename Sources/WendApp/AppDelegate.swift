import AppKit
import os
import WendCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let errorDot = NSView()
    private let errorItem = NSMenuItem()
    private let store = ConfigStore(url: Paths.user.config)
    private lazy var links = LinkHandler(store: store)
    private var watch: Timer?
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "config")

    func applicationWillFinishLaunching(_ notification: Notification) {
        store.reload()
        links.refresh(Discovery.run(.user, WorkspaceLookup()))
        links.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let glyph = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Wend")
        glyph?.isTemplate = true
        item.button?.image = glyph
        if let button = item.button {
            errorDot.wantsLayer = true
            errorDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            errorDot.layer?.cornerRadius = 3
            errorDot.frame = NSRect(x: button.bounds.maxX - 8, y: button.bounds.maxY - 8, width: 6, height: 6)
            errorDot.autoresizingMask = [.minXMargin, .minYMargin]
            button.addSubview(errorDot)
        }
        let menu = NSMenu()
        menu.addItem(errorItem)
        menu.addItem(withTitle: "Quit Wend", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        showConfigState()

        // SPEC §4.1: edits apply within 1 s; one stat per tick.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.configTick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func configTick() {
        guard let state = store.reloadIfChanged() else { return }
        switch state {
        case .missing: log.info("config: no file")
        case .loaded: log.info("config: loaded")
        case .invalid(let error, _): log.error("config error: \(error.messages.joined(separator: "; "), privacy: .public)")
        }
        links.refresh(Discovery.run(.user, WorkspaceLookup()))
        showConfigState()
    }

    private func showConfigState() {
        let error = store.error
        errorDot.isHidden = error == nil
        errorItem.isHidden = error == nil
        errorItem.title = error.map { "Config error: \($0.messages.first ?? "")" } ?? ""
        statusItem?.button?.toolTip = error.map { $0.messages.joined(separator: "\n") }
    }
}
