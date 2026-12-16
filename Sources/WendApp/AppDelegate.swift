import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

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
