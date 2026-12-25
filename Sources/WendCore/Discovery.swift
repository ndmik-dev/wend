import Foundation

/// A browser found on this Mac, with its Chromium profiles when they could be read (SPEC §6.1).
public struct InstalledBrowser: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var path: String
    /// `nil` when they could not be read; an empty list was read and has no profiles.
    public var profiles: [BrowserProfile]?

    public init(bundleID: String, name: String, path: String = "", profiles: [BrowserProfile]?) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.profiles = profiles
    }
}

public struct BrowserProfile: Sendable, Equatable {
    /// The directory under the browser's data folder (`Default`, `Profile 2`); what `--profile-directory` takes.
    public var directory: String
    public var name: String
    /// `profile_highlight_color`, a signed ARGB integer.
    public var color: Int?

    public init(directory: String, name: String, color: Int? = nil) {
        self.directory = directory
        self.name = name
        self.color = color
    }
}

public struct DiscoveryError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String
}

/// Finds apps that open https URLs; the real one asks LaunchServices.
public protocol BrowserLookup: Sendable {
    func httpsHandlers() -> [URL]
    func bundle(at url: URL) -> (bundleID: String, name: String)?
}

/// SPEC §6.1: deduplicated by bundle id (prefer /Applications, then ~/Applications), without disk images, caches,
/// App Translocation copies and Wend itself.
public func installedBrowsers(_ lookup: any BrowserLookup) -> [InstalledBrowser] {
    func rank(_ path: String) -> Int {
        if path.hasPrefix("/Applications/") { return 0 }
        if path.contains("/Applications/") { return 1 }
        return 2
    }
    var result: [InstalledBrowser] = []
    for url in lookup.httpsHandlers() {
        let path = url.path
        if path.hasPrefix("/Volumes/") || path.contains("/Caches/") || path.contains("/AppTranslocation/") { continue }
        guard let info = lookup.bundle(at: url), !info.bundleID.isEmpty, !Wend.isWend(info.bundleID) else { continue }
        let browser = InstalledBrowser(bundleID: info.bundleID, name: info.name, path: path, profiles: nil)
        if let index = result.firstIndex(where: { $0.bundleID == info.bundleID }) {
            if rank(path) < rank(result[index].path) { result[index] = browser }
        } else {
            result.append(browser)
        }
    }
    return result
}

public struct DiscoveryReport: Sendable, Equatable {
    public var browsers: [InstalledBrowser]
    public var slackWorkspaces: [SlackWorkspace]
    /// Why a source could not be used; `wend doctor` shows these (SPEC §6.1).
    public var problems: [String]

    public init(browsers: [InstalledBrowser] = [], slackWorkspaces: [SlackWorkspace] = [], problems: [String] = []) {
        self.browsers = browsers
        self.slackWorkspaces = slackWorkspaces
        self.problems = problems
    }
}

/// A Chromium browser whose profiles could not be read, so the picker cannot offer them.
public struct ProfileProblem: Sendable, Equatable {
    /// `Google Chrome profiles: Local State cannot be read (Operation not permitted)`.
    public var text: String
    /// What the owner can do about it.
    public var advice: String
}

extension DiscoveryReport {
    /// The part of `problems` that setup and Settings show: Slack not being installed is not one.
    public var profileProblems: [ProfileProblem] {
        browsers.compactMap { browser in
            guard browser.profiles == nil, let text = problems.first(where: { $0.hasPrefix("\(browser.name) profiles:") }) else { return nil }
            let advice = if text.hasSuffix("not found") {
                "Open \(browser.name) once, then open Settings again."
            } else if text.contains("cannot be read") {
                "Write its profiles in wend.json5 by hand, or give Wend Full Disk Access in System Settings."
            } else {
                "Write its profiles in wend.json5 by hand."
            }
            return ProfileProblem(text: text, advice: advice)
        }
    }
}

public enum Discovery {
    public static let maxSize = 8 << 20

    /// Chromium data folders under Application Support, by bundle id.
    public static let chromiumDataDirectories = [
        "com.google.Chrome": "Google/Chrome",
        "net.imput.helium": "net.imput.helium",
    ]

    public static func chromiumDirectory(for bundleID: String) -> String? {
        chromiumDataDirectories.first { $0.key.caseInsensitiveCompare(bundleID) == .orderedSame }?.value
    }

    public static func run(_ paths: Paths, _ lookup: any BrowserLookup) -> DiscoveryReport {
        var problems: [String] = []
        var browsers = installedBrowsers(lookup)
        for index in browsers.indices {
            guard let directory = chromiumDirectory(for: browsers[index].bundleID) else { continue }
            let file = paths.applicationSupport.appendingPathComponent(directory).appendingPathComponent("Local State")
            do {
                browsers[index].profiles = try ChromiumLocalState.profiles(from: read(file))
            } catch {
                problems.append("\(browsers[index].name) profiles: Local State \(error)")
            }
        }
        var workspaces: [SlackWorkspace] = []
        let slack = paths.applicationSupport.appendingPathComponent("Slack/storage/root-state.json")
        do {
            workspaces = try SlackRootState.workspaces(from: read(slack))
        } catch {
            problems.append("Slack workspaces: root-state.json \(error)")
        }
        return DiscoveryReport(browsers: browsers, slackWorkspaces: workspaces, problems: problems)
    }

    static func read(_ url: URL) throws(DiscoveryError) -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { throw DiscoveryError(description: "not found") }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= maxSize else { throw DiscoveryError(description: "is larger than \(maxSize >> 20) MB") }
            return try Data(contentsOf: url)
        } catch let error as DiscoveryError {
            throw error
        } catch {
            let posix = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            throw DiscoveryError(description: "cannot be read (\(posix.map { String(cString: strerror(Int32($0))) } ?? error.localizedDescription))")
        }
    }
}

private func shapeError(_ error: any Error) -> DiscoveryError {
    if case DecodingError.dataCorrupted(let context) = error, context.codingPath.isEmpty {
        return DiscoveryError(description: "is not valid JSON")
    }
    return DiscoveryError(description: "has an unexpected shape")
}

/// Chromium `Local State`: only `profile.info_cache[*].{name, profile_highlight_color}` is decoded (hard rule 5).
public enum ChromiumLocalState {
    private struct File: Decodable {
        var profile: Section?
    }

    private struct Section: Decodable {
        var info_cache: [String: Info]?
    }

    private struct Info: Decodable {
        var name: String?
        var profile_highlight_color: Int?
    }

    public static func profiles(from data: Data) throws(DiscoveryError) -> [BrowserProfile] {
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw shapeError(error)
        }
        return (file.profile?.info_cache ?? [:])
            .map { directory, info in
                let name = info.name.flatMap { $0.isEmpty ? nil : $0 } ?? directory
                return BrowserProfile(directory: directory, name: name, color: info.profile_highlight_color)
            }
            .sorted { order($0.directory) < order($1.directory) }
    }

    /// `Default`, then `Profile N` by number, then anything else by name.
    private static func order(_ directory: String) -> (Int, Int, String) {
        if directory == "Default" { return (0, 0, "") }
        if directory.hasPrefix("Profile "), let number = Int(directory.dropFirst(8)) { return (1, number, "") }
        return (2, 0, directory)
    }
}

/// Slack `root-state.json`: only `workspaces[*].{domain, id}` is decoded (hard rule 5).
public enum SlackRootState {
    private struct Workspace: Decodable {
        var domain: String?
        var id: String?
    }

    private struct ByID: Decodable {
        var workspaces: [String: Workspace]?
    }

    private struct List: Decodable {
        var workspaces: [Workspace]?
    }

    public static func workspaces(from data: Data) throws(DiscoveryError) -> [SlackWorkspace] {
        let decoder = JSONDecoder()
        let raw: [Workspace]
        do {
            raw = Array((try decoder.decode(ByID.self, from: data).workspaces ?? [:]).values)
        } catch {
            guard let list = try? decoder.decode(List.self, from: data) else { throw shapeError(error) }
            raw = list.workspaces ?? []
        }
        return raw
            .compactMap { workspace in
                guard let domain = workspace.domain, !domain.isEmpty, let id = workspace.id, id.hasPrefix("T") else { return nil }
                return SlackWorkspace(domain: domain, id: id)
            }
            .sorted { $0.domain < $1.domain }
    }
}
