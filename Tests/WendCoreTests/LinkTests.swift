import Foundation
import Testing
@testable import WendCore

private func link(_ text: String) throws -> Link {
    try Link.parse(text).get()
}

private func rejection(_ text: String) -> LinkRejection? {
    if case .failure(let reason) = Link.parse(text) { return reason }
    return nil
}

@Suite struct LinkValidationTests {
    @Test func plainLink() throws {
        let value = try link("https://acme.io/path?q=1#top")
        #expect(value.scheme == "https")
        #expect(value.host == "acme.io")
        #expect(value.path == "/path")
        #expect(value.query == "q=1")
        #expect(value.text == "https://acme.io/path?q=1#top")
        #expect(value.redacted == "https://acme.io")
    }

    @Test func schemeAndHostAreNormalised() throws {
        let value = try link("HTTPS://ACME.IO./Path")
        #expect(value.scheme == "https")
        #expect(value.host == "acme.io")
        #expect(value.path == "/Path")
        #expect(value.text == "HTTPS://ACME.IO./Path")
    }

    @Test(arguments: [
        ("https://BÜCHER.de/x", "xn--bcher-kva.de"),
        ("https://xn--bcher-kva.de/", "xn--bcher-kva.de"),
        ("https://пример.рф/", "xn--e1afmkfd.xn--p1ai"),
        ("https://exa%6Dple.com/", "example.com"),
        ("https://kate:secret@Acme.io:8443/x", "acme.io"),
        ("http://127.0.0.1:3000/", "127.0.0.1"),
        ("http://[::1]:8080/", "[::1]"),
        ("https://acme.io%2F@evil.io/", "evil.io"),
        ("https://evil.io#@acme.io", "evil.io"),
    ])
    func hostForMatching(text: String, host: String) throws {
        #expect(try link(text).host == host)
    }

    @Test func userinfoIsKeptInTheLink() throws {
        #expect(try link("https://kate@acme.io/").text == "https://kate@acme.io/")
    }

    @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "slack://open", "tg://resolve?domain=acme",
                      "data:text/html,hi", "ftp://acme.io/"])
    func otherSchemesAreRejected(text: String) {
        guard case .notHTTP(let scheme) = rejection(text) else { Issue.record("accepted \(text)"); return }
        #expect(!scheme.isEmpty)
    }

    @Test(arguments: ["--profile-directory=Default", "-n", "acme.io", "", "//acme.io/x"])
    func notAURL(text: String) {
        #expect(rejection(text) == .notHTTP(""))
    }

    @Test(arguments: ["https:///path", "https://", "https:acme.io", "http:/acme.io"])
    func noHost(text: String) {
        #expect(rejection(text) == .noHost)
    }

    @Test(arguments: ["https://acme.io/a b", "https://acme.io/\n", "\nhttps://acme.io/", "https://acme.io/\t",
                      "https://acme.io/\u{00A0}", "https://acme.io/\u{0}", "https://acme.io/\u{7F}", " https://acme.io/",
                      "https://acme.io/\u{2028}"])
    func whitespaceAndControlCharacters(text: String) {
        #expect(rejection(text) == .whitespace)
    }

    @Test func backslashIsRejected() {
        // Browsers read `\` as `/` and would open acme.io; Foundation reads the host as evil.io.
        #expect(rejection("https://acme.io\\@evil.io/") == .backslash)
        #expect(rejection("https://acme.io/a\\b") == .backslash)
    }

    @Test(arguments: ["https://acme..io/", "https://.acme.io/", "https://acme.io../", "https://ac me.io/"])
    func badHosts(text: String) {
        #expect(rejection(text) != nil)
    }

    @Test func lengthLimit() throws {
        let base = "https://acme.io/?q="
        let exact = base + String(repeating: "a", count: Link.maxLength - base.utf8.count)
        #expect(try link(exact).text.utf8.count == Link.maxLength)
        #expect(rejection(exact + "a") == .tooLong)
        #expect(rejection(base + String(repeating: "é", count: Link.maxLength)) == .tooLong)
    }

    @Test func rejectionDescriptionNamesTheSchemeOnly() {
        #expect(LinkRejection.notHTTP("javascript").description == "not http(s): javascript")
        #expect(LinkRejection.notHTTP(String(repeating: "x", count: 100) + "\n").description.count < 60)
    }
}

@Suite struct LinkCleaningTests {
    private func clean(_ text: String) throws -> String {
        try link(text).cleaned().text
    }

    @Test func removesTrackingParameters() throws {
        #expect(try clean("https://acme.io/p?utm_source=mail&id=7&utm_medium=x&fbclid=abc&gclid=1&dclid=2&msclkid=3&mc_eid=4&igshid=5#top")
                == "https://acme.io/p?id=7#top")
    }

    @Test func removesTheQueryWhenNothingIsLeft() throws {
        #expect(try clean("https://acme.io/p?utm_source=mail&utm_campaign=x#top") == "https://acme.io/p#top")
        #expect(try clean("https://acme.io/p?utm_source=mail") == "https://acme.io/p")
        #expect(try clean("https://acme.io/p?utm_source=mail&") == "https://acme.io/p")
    }

    @Test func keepsOrderEncodingAndEmptyItems() throws {
        #expect(try clean("https://acme.io/?b=%2B&utm_source=x&a=1+2&&c=%e2%9c%93&z")
                == "https://acme.io/?b=%2B&a=1+2&&c=%e2%9c%93&z")
    }

    @Test func neverTouchesAuthParameters() throws {
        let text = "https://accounts.acme.io/o?code=abc&state=xyz&authuser=1&pwd=Zm9v&si=1"
        #expect(try clean(text) == text)
    }

    @Test func similarNamesStay() throws {
        let text = "https://acme.io/?utm=1&xutm_source=2&utmsource=3&fbclid_=4&Fbclid=5"
        #expect(try clean(text) == text)
    }

    @Test func siOnlyOnItsHosts() throws {
        #expect(try clean("https://www.youtube.com/watch?v=abc&si=xyz") == "https://www.youtube.com/watch?v=abc")
        #expect(try clean("https://youtube.com/watch?si=xyz&v=abc") == "https://youtube.com/watch?v=abc")
        #expect(try clean("https://music.youtube.com/watch?v=abc&si=xyz") == "https://music.youtube.com/watch?v=abc")
        #expect(try clean("https://youtu.be/abc?si=xyz") == "https://youtu.be/abc")
        #expect(try clean("https://open.spotify.com/track/1?si=xyz") == "https://open.spotify.com/track/1")
        #expect(try clean("https://acme.io/?si=xyz") == "https://acme.io/?si=xyz")
        #expect(try clean("https://notyoutube.com/?si=xyz") == "https://notyoutube.com/?si=xyz")
        #expect(try clean("https://spotify.com/?si=xyz") == "https://spotify.com/?si=xyz")
    }

    @Test func fragmentIsNeverTouched() throws {
        let text = "https://acme.io/app#/view?utm_source=x"
        #expect(try clean(text) == text)
    }

    @Test func untouchedLinkIsIdentical() throws {
        let original = try link("https://Kate@ACME.io:8443/a%20b?x=1#f")
        #expect(original.cleaned() == original)
    }

    @Test func cleanedLinkKeepsNormalisedHost() throws {
        let cleaned = try link("https://ACME.io./?utm_source=x&a=1").cleaned()
        #expect(cleaned.host == "acme.io")
        #expect(cleaned.query == "a=1")
    }
}

@Suite struct LinkHostEdgeTests {
    @Test(arguments: ["https://a%00b.com/", "https://acme.io%2F/", "https://a%40b.io/", "http://[zz::1]/"])
    func encodedJunkInHostIsRejected(text: String) {
        #expect(rejection(text) == .badHost)
    }

    @Test func emojiHost() throws {
        #expect(try link("https://☃.net/").host == "xn--n3h.net")
    }
}

/// The URL an app is handed: the received link with only the characters a URL cannot hold encoded (SPEC §3.1).
@Suite struct HandoffURLTests {
    @Test(arguments: [
        // Raw non-ASCII next to existing escapes.
        ("https://a.io/про/%2F", "https://a.io/%D0%BF%D1%80%D0%BE/%2F"),
        ("https://a.io/проєкт/%D0%BF", "https://a.io/%D0%BF%D1%80%D0%BE%D1%94%D0%BA%D1%82/%D0%BF"),
        ("https://a.io/a[1]/%2f", "https://a.io/a%5B1%5D/%2f"),
        // A stray % is not an escape; the ones around it are.
        ("https://a.io/100%/%2F", "https://a.io/100%25/%2F"),
        ("https://a.io/%2%35/%", "https://a.io/%252%35/%25"),
        // The query and the fragment, each on its own.
        ("https://a.io/%D0%BF?q=про&r=%2F#%41", "https://a.io/%D0%BF?q=%D0%BF%D1%80%D0%BE&r=%2F#%41"),
        ("https://a.io/x?a[]=1&b=%2F", "https://a.io/x?a%5B%5D=1&b=%2F"),
        ("https://a.io/x?p=100%&b=%2F?/", "https://a.io/x?p=100%25&b=%2F?/"),
        ("https://a.io?q=про%2F", "https://a.io?q=%D0%BF%D1%80%D0%BE%2F"),
        ("https://a.io/x#про%2F?a#b", "https://a.io/x#%D0%BF%D1%80%D0%BE%2F?a%23b"),
        // The host is still turned into ASCII, and only the host.
        ("https://пошта.укр/про/%2F", "https://xn--80a1acn3a.xn--j1amh/%D0%BF%D1%80%D0%BE/%2F"),
    ])
    func onlyRawCharactersAreEncoded(text: String, expected: String) throws {
        #expect(try Link.parse(text).get().url.absoluteString == expected)
    }

    @Test(arguments: [
        "https://a.io/%7Ekate/%d0%bf/%2F?x=%d0%bf&y=%2B+%25#%41",
        "https://kate@a.io:8443/a;b=1/(c)/*?q=a/b?c@d:e",
        "https://a.io", "https://a.io/?", "https://a.io/#",
    ])
    func validLinksAreUnchanged(text: String) throws {
        #expect(try Link.parse(text).get().url.absoluteString == text)
    }

    /// A rule must not decide by one path while the browser opens another.
    @Test(arguments: ["/про/%2F", "/проєкт/%D0%BF", "/100%/%7Ekate", "/a[1]/%d0%bf", "/%2%35", "/%7Ekate/x"])
    func matchedPathIsTheHandedOffPath(path: String) throws {
        let link = try Link.parse("https://a.io\(path)").get()
        let sent = try #require(URLComponents(url: link.url, resolvingAgainstBaseURL: false)).percentEncodedPath
        #expect(Link.canonicalPath(sent) == link.path)
    }

    @Test func cleaningKeepsEscapes() throws {
        let link = try Link.parse("https://a.io/про/%2F?utm_source=x&q=про%2F").get().cleaned()
        #expect(link.url.absoluteString == "https://a.io/%D0%BF%D1%80%D0%BE/%2F?q=%D0%BF%D1%80%D0%BE%2F")
    }
}
