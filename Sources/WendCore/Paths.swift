import Foundation

/// Every file location Wend uses; tests pass a temporary home.
public struct Paths: Sendable {
    public var home: URL

    public init(home: URL) {
        self.home = home
    }

    public static var user: Paths { Paths(home: FileManager.default.homeDirectoryForCurrentUser) }

    public var config: URL { home.appendingPathComponent(".config/wend/wend.json5") }
    public var applicationSupport: URL { home.appendingPathComponent("Library/Application Support") }
}
