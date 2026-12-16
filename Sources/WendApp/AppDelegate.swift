import AppKit
import WendCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let store = ConfigStore(url: Paths.user.config)
    private lazy var links = LinkHandler(store: store)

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
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Wend", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
}
