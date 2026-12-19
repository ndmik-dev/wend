import AppKit
import os
import SwiftUI
import WendCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigStore(url: Paths.user.config)
    private lazy var links = LinkHandler(store: store)
    private var menu: MenuController?
    private lazy var model = SettingsModel(store: store)
    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?
    private let completedKey = "didOfferSetup"
    private var watch: Timer?
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "config")

    func applicationWillFinishLaunching(_ notification: Notification) {
        store.reload()
        links.refresh(Discovery.run(.user, WorkspaceLookup()))
        links.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.refresh(Discovery.run(.user, WorkspaceLookup()))
        menu = MenuController(store: store, links: links)
        menu?.showSettings = { [weak self] entry in self?.showSettings(entry) }
        menu?.openManual = { [weak self] in self?.model.openConfig() }
        model.onSetup = { [weak self] in self?.showSetup() }
        model.onChange = { [weak self] in
            guard let self else { return }
            links.refresh(model.discovery)
            menu?.showConfigState()
        }
        links.picker.onSaveRule = { [weak self] rule, profile in
            guard let self else { return false }
            return model.remember(rule, profile: profile)
        }
        installCommands()
        let defaults = UserDefaults.standard
        if Setup.shouldPresent(completed: defaults.bool(forKey: completedKey), hasConfig: store.state != .missing,
                               previous: defaults.string(forKey: Wend.previousBrowserKey), isDefault: model.isDefault) {
            showSetup()
        }

        // SPEC §4.1: edits to either file apply within one second.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.configTick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func installCommands() {
        let bar = NSMenu()
        let appMenu = NSMenu(title: "Wend")
        bar.addItem(withTitle: appMenu.title, action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Quit Wend", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        bar.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        for (name, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    @objc private func openSettings() { showSettings(nil) }

    private func showSettings(_ entry: RecentLinks.Entry?) {
        if let sheet = settingsWindow?.attachedSheet {
            NSApp.activate(ignoringOtherApps: true)
            sheet.makeKeyAndOrderFront(nil)
            return
        }
        setupWindow?.close()
        model.refresh(Discovery.run(.user, WorkspaceLookup()))
        if let entry {
            let profile = model.settings.profiles.first { $0.id == entry.targetID }
                ?? model.settings.profiles.first { "picked " + $0.bundleID == entry.targetID && $0.directory == nil }
            model.section = 2
            model.draft = UIRule(host: entry.host, target: profile?.id ?? entry.targetID ?? model.fallbackSelection)
        }
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(model: model))
            let window = NSWindow(contentViewController: controller)
            window.title = "Wend Settings"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 740, height: 520))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showSetup() {
        settingsWindow?.orderOut(nil)
        let view = SetupView(model: model) { [weak self] in self?.setupWindow?.close() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Set up Wend"
        window.styleMask.remove(.resizable)
        window.isReleasedWhenClosed = false
        window.center()
        setupWindow = window
        UserDefaults.standard.set(true, forKey: completedKey)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func configTick() {
        guard let state = store.reloadIfChanged() else { return }
        switch state {
        case .missing: log.info("config: no file")
        case .loaded: log.info("config: loaded")
        case .invalid(let error, _): log.error("\(error.logLine, privacy: .public)")
        }
        let report = Discovery.run(.user, WorkspaceLookup())
        links.refresh(report)
        model.refresh(report)
        menu?.showConfigState()
    }
}
