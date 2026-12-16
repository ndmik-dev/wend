# Gate 1 — Tasks 2–9 (2026-12-16)

Reviewer: Codex (gpt-6.2-sol, high), `git diff edc7513..96adb26`.

| # | Finding | Outcome |
|---|---|---|
| 1 | Tracking cleanup traps on IDN URLs: `rangeOfQuery` indexes point into the punycoded string | fixed: query range from the received text; reproduced first (`String index range is out of bounds`) |
| 2 | An empty profile list read from `Local State` looks like an unread one; bundle id case misses the lookup | fixed: `profiles` is `nil` only when unread; lookups ignore case |
| 3 | `/acme/../northwind` matched `/acme/**` while browsers load `/northwind` | fixed: dot segments (and `%2e`) resolved before matching |
| 4 | `profile` on a non-Chromium browser produced Chromium arguments | fixed: config error outside Chrome and Helium |
| 5 | The runner's 10 s deadline could open a link twice after a late `NSWorkspace` answer | fixed: deadline removed; the launcher answers (completion, or 5 s for spawn) |
| 6 | No notice when `else` is the fallback and the app launch failed | fixed: notice on any real failure; a rewrite that does not apply stays quiet |
| 7 | `http://<sub>.slack.com/archives/…` is rewritten though §5.3 names https | rejected: the http form opens the same conversation; rewriting it is the intent |
| 8 | IPv6 literals cannot be used in `host` rules | fixed: `[::1]` patterns accepted and matched |
