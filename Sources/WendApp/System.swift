import AppKit
import WendCore

/// LaunchServices' list of apps that open https URLs.
struct WorkspaceLookup: BrowserLookup {
    func httpsHandlers() -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
    }

    func bundle(at url: URL) -> (bundleID: String, name: String)? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        return (id, name)
    }
}

/// The live process table for the source walk (SPEC §3.2).
struct SystemProcessTable: ProcessTable {
    func process(_ pid: Int32) -> ProcessEntry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var buffer = [CChar](repeating: 0, count: 256)
        let name = proc_name(pid, &buffer, UInt32(buffer.count)) > 0
            ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            : ""
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        return ProcessEntry(pid: pid, parent: Int32(info.pbi_ppid), name: name, bundleID: bundleID)
    }
}
