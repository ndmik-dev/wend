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

/// Hands a plan to the system per SPEC §5.2; answers per §5.4. Failure texts never carry the URL.
struct SystemLauncher: Launcher {
    static let spawnTimeout = Duration.seconds(5)

    func launch(_ plan: HandoffPlan) async -> LaunchResult {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: plan.bundleID) else {
            return .failure("\(plan.bundleID) is not installed")
        }
        switch plan {
        case .open(let url, _):
            return await describe { try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
        case .profile(let bundleID, let arguments):
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.arguments = arguments
                let asked = Date()
                do {
                    let running = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                    // Started by someone else in the meantime: LaunchServices then ignores the arguments
                    // (plan 1, Task 1), so the link goes the running-browser way.
                    guard let launched = running.launchDate, launched < asked else { return .success }
                } catch let error as NSError {
                    return .failure("\(error.domain) \(error.code)")
                }
            }
            guard let executable = Bundle(url: app)?.executableURL else { return .failure("no executable in \(app.lastPathComponent)") }
            return await Spawn.run(executable.path, arguments, timeout: Self.spawnTimeout)
        }
    }

    private func describe(_ call: () async throws -> some Any) async -> LaunchResult {
        do {
            _ = try await call()
            return .success
        } catch let error as NSError {
            return .failure("\(error.domain) \(error.code)")
        }
    }
}
