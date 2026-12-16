import AppKit
import os
import WendCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigStore(url: Paths.user.config)
    private lazy var links = LinkHandler(store: store)
    private var menu: MenuController?
    private var watch: Timer?
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "config")

    func applicationWillFinishLaunching(_ notification: Notification) {
        store.reload()
        links.refresh(Discovery.run(.user, WorkspaceLookup()))
        links.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = MenuController(store: store, links: links)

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
        menu?.showConfigState()
    }
}
