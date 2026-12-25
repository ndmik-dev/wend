# Wend

A macOS link router. It is the default browser on paper; in practice it
decides, for every clicked link, which browser, browser profile or native app
should open it, and opens it there.

## Why

- Work is split across several clients. Each has its own Slack workspace,
  Google account, Jira, Confluence and GitLab, kept apart in separate Chrome
  and Helium profiles. A link from Slack, Telegram or Calendar opens in
  whichever profile happens to be in front, and gets copied by hand into the
  right one.
- Meeting links from a calendar event should open in the Google profile of
  that calendar's account, or in the Zoom app, without thinking.
- Existing routers (Velja, OpenIn, Choosy, Finicky, Junction) each cover part
  of this. None explains why a link went where it did, none can be tested
  from a terminal, and calendar-aware routing is missing everywhere.

## What it answers, in order

1. On click: the link opens in the right place, with no window in between,
   when a rule is sure.
2. When no rule is sure: a picker near the pointer, ready for one key press.
3. On demand: why a link went where it did (`wend explain`), and what a rule
   change would do before it is saved (`wend test`).
4. Later: the next meeting in the menu bar with "Join in …", and
   calendar-account rules for meeting links.

## Not doing

- No network requests: no telemetry, no update check, no short-link
  expansion.
- No browsing history. Diagnostics keep the host and the decision, never the
  full URL.
- No reading of cookies, passwords, tabs or browsing data. Only profile
  names and colours from browser `Local State`, and workspace ids from
  Slack.
- No Zoom links to the Zoom app yet: it is not installed on the owner's Mac, so it cannot
  be tested.
- No App Store build: the sandbox forbids what Wend has to do.
- No sync service. The config is a file; sync it however you like.

## Owner

Personal tool on one Mac first (Apple Silicon, macOS 27, target macOS 14+),
published on GitHub and through a Homebrew tap (`ndmik-dev/tap/wend`) once it is
stable. English interface. Nothing may depend on the owner's name, accounts
or clients: examples use made-up names.
