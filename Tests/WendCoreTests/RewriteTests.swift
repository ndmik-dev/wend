import Testing
@testable import WendCore

private let teams = ["acme": "T0ACME0001", "northwind-team": "T0NORTHWND"]

private func slack(_ text: String) -> String? {
    rewrite(try! Link.parse(text).get(), .slack, slackTeams: teams)?.absoluteString
}

private func telegram(_ text: String) -> String? {
    rewrite(try! Link.parse(text).get(), .telegram, slackTeams: [:])?.absoluteString
}

@Suite struct SlackRewriteTests {
    @Test(arguments: [
        ("https://acme.slack.com/archives/C0ACME00001", "slack://channel?team=T0ACME0001&id=C0ACME00001"),
        ("https://acme.slack.com/archives/D0KATE00001/", "slack://channel?team=T0ACME0001&id=D0KATE00001"),
        ("https://northwind-team.slack.com/archives/G0PRIVATE01", "slack://channel?team=T0NORTHWND&id=G0PRIVATE01"),
        ("https://acme.slack.com/archives/C0ACME00001/p1796023230542609",
         "slack://channel?team=T0ACME0001&id=C0ACME00001&message=1796023230.542609"),
        ("https://acme.slack.com/archives/D0KATE00001/p1797418222245249?thread_ts=1797417842.424219&cid=D0KATE00001",
         "slack://channel?team=T0ACME0001&id=D0KATE00001&message=1797418222.245249&thread_ts=1797417842.424219"),
        ("https://ACME.slack.com/archives/C0ACME00001?foo=bar", "slack://channel?team=T0ACME0001&id=C0ACME00001"),
        ("https://app.slack.com/client/T0ACME0001/C0OTHER0001", "slack://channel?team=T0ACME0001&id=C0OTHER0001"),
        ("https://app.slack.com/client/T0ACME0001/C0OTHER0001/", "slack://channel?team=T0ACME0001&id=C0OTHER0001"),
    ])
    func rewrites(text: String, expected: String) {
        #expect(slack(text) == expected)
    }

    @Test(arguments: [
        "https://slack.com/",
        "https://slack.com/help/articles/1",
        "https://acme.slack.com/",
        "https://acme.slack.com/archives/",
        "https://acme.slack.com/archives/X0ACME00001",
        "https://acme.slack.com/archives/c0acme00001",
        "https://acme.slack.com/archives/C0ACME00001/p123",
        "https://acme.slack.com/archives/C0ACME00001/p17960232305426090",
        "https://acme.slack.com/archives/C0ACME00001/details",
        "https://acme.slack.com/messages/C0ACME00001",
        "https://unknown.slack.com/archives/C0ACME00001",
        "https://a.acme.slack.com/archives/C0ACME00001",
        "https://acme.slack.com.evil.io/archives/C0ACME00001",
        "https://acmeslack.com/archives/C0ACME00001",
        "https://app.slack.com/client/T0OTHER001/C0OTHER0001",
        "https://app.slack.com/client/T0OTHER001",
        "https://app.slack.com/client/X0OTHER001/C0OTHER0001",
        "https://app.slack.com/client/T0OTHER001/C0OTHER0001/thread/C0OTHER0001-1796023230.542609",
        "https://acme.slack.com/archives/C0ACME00001/p1796023230542609?thread_ts=abc",
    ])
    func nearMissesGoToElse(text: String) {
        #expect(slack(text) == nil)
    }
}

@Suite struct TelegramRewriteTests {
    @Test(arguments: [
        ("https://t.me/acme_news", "tg://resolve?domain=acme_news"),
        ("https://t.me/Acme/", "tg://resolve?domain=Acme"),
        ("https://t.me/acme_news/42", "tg://resolve?domain=acme_news&post=42"),
        ("https://t.me/+AbCdEf_-123", "tg://join?invite=AbCdEf_-123"),
        ("https://t.me/joinchat/AbCdEf123", "tg://join?invite=AbCdEf123"),
        ("https://t.me/c/1234567890/77", "tg://privatepost?channel=1234567890&post=77"),
        ("https://T.ME/acme", "tg://resolve?domain=acme"),
    ])
    func rewrites(text: String, expected: String) {
        #expect(telegram(text) == expected)
    }

    @Test(arguments: ["s", "c", "share", "addstickers", "addemoji", "addtheme", "joinchat", "proxy", "socks", "iv",
                      "login", "invoice", "boost", "bg", "confirmphone", "setlanguage"])
    func reservedPathsGoToElse(name: String) {
        #expect(telegram("https://t.me/\(name)") == nil)
        #expect(telegram("https://t.me/\(name)/1") == nil)
    }

    @Test(arguments: [
        "https://t.me/",
        "https://t.me/+380501234567",
        "https://t.me/+",
        "https://t.me/abc",
        "https://t.me/1acme",
        "https://t.me/acme-news",
        "https://t.me/\(String(repeating: "a", count: 33))",
        "https://t.me/acme_news/x",
        "https://t.me/acme_news/1/2",
        "https://t.me/c/abc/1",
        "https://t.me/c/123",
        "https://t.me/joinchat/",
        "https://t.me/acme_bot?start=ref1",
        "https://t.me/acme_news/42?comment=1",
        "https://t.me/acme_news#x",
        "https://telegram.org/acme",
        "https://t.me.evil.io/acme_news",
        "https://www.t.me/acme_news",
        "https://t.me/%61cme_news",
    ])
    func nearMissesGoToElse(text: String) {
        #expect(telegram(text) == nil)
    }

    @Test func longestAndShortestNames() {
        #expect(telegram("https://t.me/abcd") == "tg://resolve?domain=abcd")
        #expect(telegram("https://t.me/a\(String(repeating: "b", count: 31))") != nil)
    }
}
