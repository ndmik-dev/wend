import Foundation

/// A received URL that passed SPEC §3.1: http(s), a host, no whitespace or control characters, at most 32 KB.
public struct Link: Sendable, Equatable {
    public static let maxLength = 32 << 10

    /// The URL as received (and, after `cleaned()`, without tracking parameters).
    public let text: String
    /// `text` with only the characters a URL cannot hold encoded; its escapes stay as received.
    public let url: URL
    /// Lowercased.
    public let scheme: String
    /// Lowercased, IDNA ASCII, no trailing dot; never includes userinfo or port. Only this is matched.
    public let host: String
    /// In the form of `canonicalPath`, with dot segments resolved as browsers do (`/a/../b` → `/b`); only for matching.
    public let path: String
    /// `path` with the escapes as received: a rewrite takes only ids spelled plainly (SPEC §5.3).
    let receivedPath: String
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
        let parts = Parts(text)
        guard let url = URL(string: parts.encoded) else { return .failure(.unparsable) }
        return .success(Link(text: text, url: url, scheme: scheme, host: host,
                             path: removeDotSegments(canonicalPath(parts.path)), receivedPath: removeDotSegments(parts.path),
                             query: queryRange(text).map { String(text[$0]) }))
    }

    /// The query in the received text: after the first `?`, up to the first `#`. Not `URLComponents.rangeOfQuery`,
    /// whose indexes point into the punycoded form of an IDN URL.
    static func queryRange(_ text: String) -> Range<String.Index>? {
        guard let mark = text.firstIndex(of: "?") else { return nil }
        let hash = text.firstIndex(of: "#")
        if let hash, hash < mark { return nil }
        return text.index(after: mark)..<(hash ?? text.endIndex)
    }

    /// The received text split where a URL splits, with raw characters encoded. Foundation is given only the result:
    /// from a part that needs any encoding it also encodes the `%` of valid escapes, so `/про/%2F` became `/…/%252F`,
    /// another page than the one the rules matched.
    private struct Parts {
        /// Scheme, `://` and authority, as received.
        var origin: Substring
        var path: String
        /// `?` and the query, `#` and the fragment; empty when there is none.
        var query = ""
        var fragment = ""

        var encoded: String { origin + path + query + fragment }

        init(_ text: String) {
            let start = text.range(of: "://")?.upperBound ?? text.endIndex
            let end = text[start...].firstIndex { "/?#".contains($0) } ?? text.endIndex
            origin = text[..<end]
            let hash = text[end...].firstIndex(of: "#") ?? text.endIndex
            let mark = text[end..<hash].firstIndex(of: "?") ?? hash
            path = Link.encodingRaw(text[end..<mark], keeping: Link.pathBytes)
            if mark < hash { query = "?" + Link.encodingRaw(text[mark..<hash].dropFirst(), keeping: Link.queryBytes) }
            if hash < text.endIndex { fragment = "#" + Link.encodingRaw(text[hash...].dropFirst(), keeping: Link.queryBytes) }
        }
    }

    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
    private static let pathBytes = unreserved.union("/!$&'()*+,;=:@".utf8)
    /// A query or a fragment.
    private static let queryBytes = pathBytes.union("?".utf8)

    /// Percent-encodes every byte that is neither in `allowed` nor part of a valid escape; a stray `%` becomes `%25`.
    /// Escapes stay as they are, or with `canonical` lose their second spellings: uppercase, unreserved ones decoded.
    private static func encodingRaw(_ text: some StringProtocol, keeping allowed: Set<UInt8>, canonical: Bool = false) -> String {
        let bytes = Array(text.utf8)
        let digits = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        func encode(_ byte: UInt8) {
            result += [UInt8(ascii: "%"), digits[Int(byte >> 4)], digits[Int(byte & 15)]]
        }
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "%"), index + 2 < bytes.count,
               let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]) {
                let decoded = high << 4 | low
                if !canonical {
                    result += bytes[index...index + 2]
                } else if unreserved.contains(decoded) {
                    result.append(decoded)
                } else {
                    encode(decoded)
                }
                index += 3
                continue
            }
            if allowed.contains(byte) { result.append(byte) } else { encode(byte) }
            index += 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// One spelling for equivalent paths, for a link and a rule alike (SPEC §4.2): characters a path cannot hold are
    /// percent-encoded, hex digits are uppercase, encoded unreserved characters are decoded. `%2F` stays encoded, as
    /// it is not a segment boundary. `?` and `#` stay as they are: no path has them, so a rule with one matches nothing.
    static func canonicalPath(_ path: some StringProtocol) -> String {
        encodingRaw(path, keeping: pathBytes.union("?#".utf8), canonical: true)
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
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
