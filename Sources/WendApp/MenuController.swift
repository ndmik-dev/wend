import AppKit
import os
import ServiceManagement
import WendCore

/// The menu bar item (SPEC §7.2). The menu is rebuilt each time it opens, so every line is current.
@MainActor
final class MenuController: NSObject, NSMenuDelegate {
    private let store: ConfigStore
    private let links: LinkHandler
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "menu")
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let errorDot = NSView()
    private let menu = NSMenu()
    private static let rightEdge: CGFloat = 210

    init(store: ConfigStore, links: LinkHandler) {
        self.store = store
        self.links = links
        super.init()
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
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        showConfigState()
    }

    func showConfigState() {
        let error = store.error
        errorDot.isHidden = error == nil
        item.button?.toolTip = error.map { $0.messages.joined(separator: "\n") }
    }

    // MARK: Building

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()
        let hasFile = FileManager.default.fileExists(atPath: store.url.path)

        if let error = store.error {
            let first = error.messages.first ?? ""
            let split = first.range(of: ": ")
            let place = split.map { String(first[..<$0.lowerBound]) }
            let message = split.map { String(first[$0.upperBound...]) } ?? first
            menu.addItem(label(place.map { "Config error: \($0)" } ?? "Config error", color: .systemRed))
            let rest = error.messages.count > 1 ? " (+\(error.messages.count - 1) more)" : ""
            let fallback = if case .invalid(_, _?) = store.state { "The last good config is in use." } else { "Wend uses its defaults." }
            menu.addItem(label(wrap("\(message)\(rest). \(fallback)"), color: .secondaryLabelColor))
            menu.addItem(action("Open config", #selector(openConfig)))
            menu.addItem(.separator())
        }

        if let pending = links.picker.reopen.link(at: now) {
            menu.addItem(action(pending.link?.host ?? "link", #selector(reopen), title: "Reopen last link"))
            menu.addItem(.separator())
        }

        let recent = links.recent.entries
        if !recent.isEmpty {
            menu.addItem(.sectionHeader(title: "Recent"))
            for entry in recent {
                let text = NSMutableAttributedString(string: entry.host)
                text.append(NSAttributedString(string: " → \(entry.target)", attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
                let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                row.attributedTitle = text
                row.isEnabled = false
                menu.addItem(row)
            }
            menu.addItem(.separator())
        }

        let ask = links.ask
        let askItem = NSMenuItem(title: "Ask every time", action: nil, keyEquivalent: "")
        if let left = ask.minutesLeft(at: now) { askItem.attributedTitle = titled("Ask every time", right: "\(left) min") }
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let active = ask.isActive(at: now)
        for (title, minutes) in [("For 15 minutes", 15), ("For 1 hour", 60)] {
            let choice = action(title, #selector(askFor(_:)))
            choice.tag = minutes
            choice.state = active && ask.minutes == minutes ? .on : .off
            submenu.addItem(choice)
        }
        submenu.addItem(.separator())
        let stop = action("Stop asking", #selector(stopAsking))
        stop.isEnabled = active
        submenu.addItem(stop)
        askItem.submenu = submenu
        menu.addItem(askItem)
        menu.addItem(.separator())

        if store.error == nil {
            let open = action(hasFile ? "Open config" : "No config: run wend init", #selector(openConfig))
            open.isEnabled = hasFile
            menu.addItem(open)
        }
        if !isDefaultBrowser { menu.addItem(action("Set as default browser", #selector(setDefaultBrowser))) }
        let login = action("Open at login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Wend", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func action(_ right: String, _ selector: Selector, title: String) -> NSMenuItem {
        let item = action(title, selector)
        item.attributedTitle = titled(title, right: right)
        return item
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    private func label(_ text: String, color: NSColor) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: NSFont.menuFont(ofSize: 0)])
        item.isEnabled = false
        return item
    }

    /// The title, then grey text flush right, as in the mockup.
    private func titled(_ title: String, right: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: Self.rightEdge)]
        let text = NSMutableAttributedString(string: title, attributes: [.paragraphStyle: style, .font: NSFont.menuFont(ofSize: 0)])
        text.append(NSAttributedString(string: "\t\(right)", attributes: [
            .paragraphStyle: style, .font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return text
    }

    private func wrap(_ text: String, width: Int = 42) -> String {
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ") {
            if !line.isEmpty, line.count + 1 + word.count > width {
                lines.append(line)
                line = ""
            }
            line += line.isEmpty ? String(word) : " \(word)"
        }
        if !line.isEmpty { lines.append(line) }
        return lines.joined(separator: "\n")
    }

    // MARK: Actions

    @objc private func reopen() {
        links.picker.reopenLast()
    }

    @objc private func askFor(_ sender: NSMenuItem) {
        links.ask.start(minutes: sender.tag, at: Date())
    }

    @objc private func stopAsking() {
        links.ask.stop()
    }

    @objc private func openConfig() {
        if !NSWorkspace.shared.open(store.url) { NSWorkspace.shared.activateFileViewerSelecting([store.url]) }
    }

    private var isDefaultBrowser: Bool {
        ["http", "https"].allSatisfy { scheme in
            NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://example.com")!)
                .flatMap { Bundle(url: $0)?.bundleIdentifier }
                .map(Wend.isWend) ?? false
        }
    }

    /// SPEC §3.1: store the current handler as the fallback, ask for both schemes, then read both back.
    @objc private func setDefaultBrowser() {
        let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        if let current, !Wend.isWend(current) { UserDefaults.standard.set(current, forKey: Wend.previousBrowserKey) }
        let app = Bundle.main.bundleURL
        Task {
            for scheme in ["http", "https"] {
                do {
                    try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme)
                } catch {
                    log.info("default for \(scheme, privacy: .public): \((error as NSError).code)")
                }
            }
            log.info("default browser: \(self.isDefaultBrowser ? "Wend" : "not Wend", privacy: .public)")
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log.error("open at login: \(error.localizedDescription, privacy: .public)")
        }
    }
}
