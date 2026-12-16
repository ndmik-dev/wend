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

func handler(_ scheme: String) -> String? {
    NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://example.com")!)
        .flatMap { Bundle(url: $0)?.bundleIdentifier }
}

let environment = CLIEnvironment(
    paths: .user,
    lookup: WorkspaceLookup(),
    handlers: { (handler("http"), handler("https")) },
    previousBrowser: UserDefaults(suiteName: Wend.bundleIdentifier)?.string(forKey: Wend.previousBrowserKey))
let result = CLI.run(Array(CommandLine.arguments.dropFirst()), environment)
FileHandle.standardOutput.write(Data(result.stdout.utf8))
FileHandle.standardError.write(Data(result.stderr.utf8))
exit(result.code)
