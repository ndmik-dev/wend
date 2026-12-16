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
