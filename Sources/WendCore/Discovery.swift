/// A browser found on this Mac, with its Chromium profiles when they could be read (SPEC §6.1).
public struct InstalledBrowser: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var profiles: [BrowserProfile]

    public init(bundleID: String, name: String, profiles: [BrowserProfile]) {
        self.bundleID = bundleID
        self.name = name
        self.profiles = profiles
    }
}

public struct BrowserProfile: Sendable, Equatable {
    /// The directory under the browser's data folder (`Default`, `Profile 2`); what `--profile-directory` takes.
    public var directory: String
    public var name: String

    public init(directory: String, name: String) {
        self.directory = directory
        self.name = name
    }
}
