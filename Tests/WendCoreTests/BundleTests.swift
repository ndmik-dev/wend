import Foundation
import Testing
@testable import WendCore

private struct NoBrowsers: BrowserLookup {
    func httpsHandlers() -> [URL] { [] }
    func bundle(at url: URL) -> (bundleID: String, name: String)? { nil }
}

@Suite struct BundleTests {
    private static let plistURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Bundling/Info.plist")

    private func plist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.plistURL)
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test func bundleIdentifierMatchesInfoPlist() throws {
        #expect(try plist()["CFBundleIdentifier"] as? String == Wend.bundleIdentifier)
    }

    @Test func cliVersionMatchesInfoPlist() throws {
        let version = try #require(try plist()["CFBundleShortVersionString"] as? String)
        #expect(CLI.run(["--version"], CLIEnvironment(paths: Paths(home: URL(fileURLWithPath: "/nonexistent")), lookup: NoBrowsers(),
                                                      handlers: { (nil, nil) }, previousBrowser: nil)).stdout == "wend \(version)\n")
    }

    @Test func infoPlistClaimsHTTPAndHTTPS() throws {
        let types = try #require(try plist()["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(Set(schemes) == ["http", "https"])
        #expect(types.allSatisfy { $0["CFBundleTypeRole"] as? String == "Viewer" })
    }

    @Test func menuBarOnly() throws {
        #expect(try plist()["LSUIElement"] as? Bool == true)
    }
}
