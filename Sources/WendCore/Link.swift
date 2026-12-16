import Foundation

/// A received URL that passed SPEC §3.1: http(s), a host, no whitespace or control characters, at most 32 KB.
public struct Link: Sendable, Equatable {
    public static let maxLength = 32 << 10

    /// The URL as received (and, after `cleaned()`, without tracking parameters); this is what is handed off.
    public let text: String
    public let url: URL
    /// Lowercased.
    public let scheme: String
    /// Lowercased, IDNA ASCII, no trailing dot; never includes userinfo or port. Only this is matched.
    public let host: String
    /// Percent-encoded, with dot segments resolved as browsers do (`/a/../b` → `/b`); only for matching.
    public let path: String
    /// Percent-encoded, as received.
    public let query: String?

    /// All that logs and notifications may carry (hard rule 4).
    public var redacted: String { "\(scheme)://\(host)" }

    public static func parse(_ text: String) -> Result<Link, LinkRejection> {
        guard text.utf8.count <= maxLength else { return .failure(.tooLong) }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard !text.unicodeScalars.contains(where: forbidden.contains) else { return .failure(.whitespace) }
        guard !text.contains("\\") else { return .failure(.backslash) }
        guard let components = URLComponents(string: text) else { return .failure(.unparsable) }
        let scheme = components.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else { return .failure(.notHTTP(scheme)) }
        guard let decoded = components.host, !decoded.isEmpty else { return .failure(.noHost) }
        guard let host = normalise(host: decoded) else { return .failure(.badHost) }
        guard let url = URL(string: text) else { return .failure(.unparsable) }
        return .success(Link(text: text, url: url, scheme: scheme, host: host,
                             path: removeDotSegments(components.percentEncodedPath), query: queryRange(text).map { String(text[$0]) }))
    }

    /// The query in the received text: after the first `?`, up to the first `#`. Not `URLComponents.rangeOfQuery`,
    /// whose indexes point into the punycoded form of an IDN URL.
    static func queryRange(_ text: String) -> Range<String.Index>? {
        guard let mark = text.firstIndex(of: "?") else { return nil }
        let hash = text.firstIndex(of: "#")
        if let hash, hash < mark { return nil }
        return text.index(after: mark)..<(hash ?? text.endIndex)
    }

    /// RFC 3986 §5.2.4, with `%2e` read as `.` like browsers do.
    static func removeDotSegments(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path.isEmpty ? "" : path }
        let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        var output: [Substring] = []
        for (index, segment) in segments.enumerated() {
            let decoded = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
            let last = index == segments.count - 1
            if decoded == "." || decoded == ".." {
                if decoded == "..", !output.isEmpty { output.removeLast() }
                if last { output.append("") }
            } else {
                output.append(segment)
            }
        }
        return "/" + output.joined(separator: "/")
    }

    static func normalise(host decoded: String) -> String? {
        let forbidden = CharacterSet(charactersIn: "/?#@\\%[]:").union(.whitespacesAndNewlines).union(.controlCharacters)
        if decoded.hasPrefix("[") {
            let inner = decoded.dropFirst().dropLast()
            let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF:.")
            guard decoded.hasSuffix("]"), !inner.isEmpty, inner.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
            return decoded.lowercased()
        }
        guard !decoded.unicodeScalars.contains(where: forbidden.contains) else { return nil }
        var ascii = URLComponents()
        ascii.host = decoded
        guard var host = ascii.encodedHost?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard !labels.contains(where: \.isEmpty), host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return host
    }

    // MARK: Cleaning (SPEC §5.1)

    private static let trackingNames: Set<Substring> = ["fbclid", "gclid", "dclid", "msclkid", "mc_eid", "igshid"]

    /// Removes tracking parameters by editing the received text, so every other parameter, their order,
    /// percent-encoding and the fragment stay byte for byte.
    public func cleaned() -> Link {
        guard let range = Self.queryRange(text) else { return self }
        let items = text[range].split(separator: "&", omittingEmptySubsequences: false)
        let kept = items.filter { !isTracking($0.prefix { $0 != "=" }) }
        guard kept.count < items.count else { return self }
        var result = text
        if kept.allSatisfy(\.isEmpty) {
            result.replaceSubrange(text.index(before: range.lowerBound)..<range.upperBound, with: "")
        } else {
            result.replaceSubrange(range, with: kept.joined(separator: "&"))
        }
        return (try? Link.parse(result).get()) ?? self
    }

    private func isTracking(_ name: Substring) -> Bool {
        if name.hasPrefix("utm_") || Self.trackingNames.contains(name) { return true }
        guard name == "si" else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be" || host == "open.spotify.com"
    }
}

public enum LinkRejection: Error, Sendable, Equatable, CustomStringConvertible {
    case tooLong
    case whitespace
    case backslash
    case unparsable
    case notHTTP(String)
    case noHost
    case badHost

    public var description: String {
        switch self {
        case .tooLong: "longer than 32 KB"
        case .whitespace: "contains whitespace or control characters"
        case .backslash: "contains a backslash"
        case .unparsable: "not a URL"
        case .notHTTP(let scheme):
            // The scheme only: the rest of a rejected URL is never logged (hard rule 4).
            "not http(s): \(String(scheme.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }.prefix(32)).nonEmpty ?? "no scheme")"
        case .noHost: "no host"
        case .badHost: "invalid host"
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
