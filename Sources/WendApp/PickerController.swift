import AppKit
import os
import SwiftUI
import WendCore

/// Backtern's switcher pattern: borderless, non-activating, takes the keyboard, floats on the active Space.
private final class PickerPanel: NSPanel {
    /// Sees every key before the hosted view; `true` when handled.
    var onKey: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Shows queued links one at a time near the pointer (SPEC §7.1). Cancel keeps the link for "Reopen last link".
@MainActor
final class PickerController: NSObject {
    /// The owner picked a target or a discovered browser for this link.
    var onChoose: ((PendingLink, PickerRow.Action, Config) -> Void)?
    /// Builds the state for a link with the current config and discovery.
    var makeState: ((PendingLink) -> PickerState)?

    private(set) var reopen = ReopenSlot()
    private let log = Logger(subsystem: Wend.bundleIdentifier, category: "picker")
    private var queue = PickerQueue()
    private var state: PickerState?
    private let icons = IconCache()
    private lazy var panel: PickerPanel = {
        let panel = PickerPanel(contentRect: NSRect(x: 0, y: 0, width: PickerView.width, height: 200),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onKey = { [weak self] event in self?.key(event) ?? false }
        return panel
    }()
    private lazy var hosting: NSHostingView<PickerView> = {
        let view = NSHostingView(rootView: PickerView(state: state!, waiting: 0, icons: icons, choose: { _ in }))
        // Intrinsic size only: `render()` sets the frame itself, keeping the top edge.
        view.sizingOptions = [.intrinsicContentSize]
        return view
    }()

    /// Any new link ends the reopen window (SPEC §7.1).
    func linkArrived() {
        reopen.linkArrived()
    }

    func add(_ link: PendingLink) {
        if queue.add(link) { show(link) } else { render() }
    }

    func reopenLast() {
        guard let link = reopen.take(at: Date()) else { return }
        add(link)
    }

    // MARK: Showing

    private func show(_ link: PendingLink) {
        guard let makeState else { return }
        state = makeState(link)
        panel.contentView = hosting
        render()
        placeNearPointer()
        monitorOutsideClicks()
        panel.makeKeyAndOrderFront(nil)
        log.info("shown: \(link.link?.host ?? "invalid link", privacy: .public)")
    }

    private func render() {
        guard let state else { return }
        hosting.rootView = PickerView(state: state, waiting: queue.waiting, icons: icons) { [weak self] row in self?.choose(row) }
        let size = hosting.fittingSize
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: PickerView.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    private func placeNearPointer() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let size = panel.frame.size
        var origin = NSPoint(x: pointer.x - 24, y: pointer.y - 12 - size.height)
        if let bounds = screen?.visibleFrame {
            origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
            origin.y = min(max(origin.y, bounds.minY + 8), bounds.maxY - size.height - 8)
        }
        panel.setFrameOrigin(origin)
    }

    /// Closes the shown link and moves to the next one in the queue.
    private func close() {
        for monitor in clickMonitors { NSEvent.removeMonitor(monitor) }
        clickMonitors.removeAll()
        state = nil
        panel.orderOut(nil)
        if let next = queue.next() { show(next) }
    }

    // MARK: Keys

    private func key(_ event: NSEvent) -> Bool {
        guard var current = state else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers ?? ""
        if flags.contains(.command) {
            switch characters.lowercased() {
            case "c": copy(current.pending.text); close(); return true
            case "r":
                if let row = current.selected, let snippet = current.ruleSnippet(for: row) { copy(snippet) }
                return true
            default: return false
            }
        }
        switch event.keyCode {
        case 53: cancel(); return true
        case 36, 76:
            if let row = current.selected { choose(row) }
            return true
        case 126: current.moveSelection(-1)
        case 125: current.moveSelection(1)
        case 51: current.deleteBackward()
        default:
            guard !flags.contains(.control), let character = characters.first, !character.isNewline else { return false }
            if let digit = character.wholeNumberValue, (1...9).contains(digit) {
                if let row = current.row(forKey: digit) { choose(row) }
                return true
            }
            guard character.isLetter || character.isNumber || character.isPunctuation || character == " " else { return false }
            current.type(String(character))
        }
        state = current
        render()
        return true
    }

    private func choose(_ row: PickerRow) {
        guard let state else { return }
        if row.action == .copy {
            copy(state.pending.text)
        } else {
            onChoose?(state.pending, row.action, state.config)
        }
        close()
    }

    private func cancel() {
        guard let pending = state?.pending else { return }
        reopen.keep(pending, at: Date())
        close()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // Another app can take focus during a handoff. Only a deliberate outside click dismisses the picker.
    private var clickMonitors: [Any] = []

    private func monitorOutsideClicks() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            if event.window !== self?.panel { self?.cancel() }
            return event
        }) { clickMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            self?.cancel()
        }) { clickMonitors.append(global) }
    }
}
