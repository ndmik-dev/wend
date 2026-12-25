# Wend — spec

What Wend receives, how it decides, where it hands a link off, and the rules
it may not break. Platform behaviour below was checked by the Task 1
spike of plan 1 (2026-12-16); its results are recorded under that step.

## 1. Hard rules

1. **Never lose a link.** Every received `http(s)` URL is handed off to a
   target, or shown in the picker. Only the owner's cancel or dismissal of
   the picker drops it, and even then it stays reopenable (§7.1). If a
   handoff fails (§5.4), Wend hands the URL to the fallback browser (§4.1)
   and says so in a notification; if that fails too, the picker opens with
   the URL and a Copy action. If a target may already have the link (§5.4),
   nothing else opens it and the picker asks the owner. Wend guarantees the handoff, not what the
   receiving app does with it.
2. **Never open a link in Wend itself.** The fallback browser and every
   target are checked against Wend's own bundle id, and `else` chains
   (§5.2) must end within 3 steps without a cycle. A config that breaks
   this is rejected by `wend validate` and by the app on load.
3. **No network requests** of its own. No telemetry, no update check, no
   short-link expansion, no favicon fetching.
4. **No URL is stored in full.** Logs, the unified log, the recent list and
   notifications carry scheme, host and rule name only. Path, query and
   fragment live only in memory (the picker, "Reopen last link") and are
   never written as history. The owner can explicitly save a folder condition in a rule.
5. **Read only what §6 names.** Browser `Local State` →
   `profile.info_cache[*].{name, profile_highlight_color}`; Slack
   `root-state.json` → `workspaces[*].{domain, id, name}`. Parsers decode
   only those fields. Never cookies, history, tabs or credentials.
6. **Write only** the manual `~/.config/wend/wend.json5` through `wend init`
   when absent, Wend's own `UserDefaults`, and the separate app-managed
   `rules.ui.json5` in that directory. Never rewrite the manual config.
   Manual rules take priority. The app and CLI share the merged settings.
7. **Processes start with an argument array**, never through a shell, and
   only with a URL that passed §3.1. The URL is the last argument, after
   `--`.
8. Interface strings, code, comments, docs and commits are English.
   Examples, fixtures and review notes use made-up names (Acme, Northwind,
   Kate), never the owner's real hosts, profiles or workspaces.

## 2. Flow

```
GURL Apple Event
→ validate URL (§3.1)
→ context: source app, modifiers (§3)
→ clean URL (§5.1)
→ rules: Option held → picker; else first match wins (§4)
→ target: rewrite, then hand off (§5)
→ on failure: else chain, then fallback, then picker (§1.1)
→ not confirmed: picker, no other target (§5.4)
```

The same pipeline, without the Apple Event and the handoff, runs in
`wend test` and `wend explain` (§8). It lives in `WendCore`, which has no
AppKit dependency.

## 3. Input and context

### 3.1 URL

- Only `http` and `https` are routed. Any other scheme that reaches the
  handler is dropped with a log line naming the scheme only; it is never
  passed to `NSWorkspace` or a process.
- An `http(s)` URL that fails the validation below is never handed off,
  but never lost either (hard rule 1): the picker shows it with Copy only.
- Validation: parses with `URLComponents`, has a host, no whitespace or
  control characters, at most 32 KB. Host normalised: lowercase, IDNA to
  ASCII, no trailing dot. Userinfo (`user@host`) is kept but never used for
  matching.
- What is handed off is the received link with only the characters a URL
  cannot hold percent-encoded, in the path, query and fragment alike.
  Escapes stay as received (`/про/%2F` keeps its `%2F`), a `%` that starts
  no escape becomes `%25`, and a valid link does not change. Rules match
  this same path (§4.2). A Chromium profile gets the text as received and
  encodes it itself.
- Registration: `http` and `https` in `CFBundleURLTypes` (role `Viewer`);
  enough to become default. An ad-hoc signed Wend is not listed in System
  Settings → Default web browser, with or without a `public.html` document
  type, so "Set as default browser" in the menu (§7.2) is the way in.
  Recheck the listing with the Developer ID build.
- Becoming default: `NSWorkspace.setDefaultApplication(at:toOpenURLsWithScheme:)`
  (async) for `http`, then `https`. The system shows one prompt per scheme;
  accepting either one set both. So success is not the completion result:
  read both handlers back, and Wend is default only when both are Wend.
  Before that, the previous handler is stored in `UserDefaults` and
  offered as the initial fallback.
- The `kInternetEventClass`/`kAEGetURL` handler is installed in
  `applicationWillFinishLaunching`, from an AppKit `NSApplicationDelegate`;
  it receives the cold-launch event before `applicationDidFinishLaunching`.
  `application(_:open:)` is not implemented, so a URL is never handled
  twice.
- URLs are handled in arrival order. While the picker is open, new links
  that also need the picker queue behind it (the header shows "+2 more");
  links that a rule decides are handed off at once.

### 3.2 Source app

Best effort; a rule that names a source never matches an unknown source.

1. Read `keySenderPIDAttr` (and `keySenderAuditTokenAttr` when present).
2. PID → `NSRunningApplication`. Without a bundle id (helper, XPC service),
   walk parents with `proc_pidinfo(PROC_PIDTBSDINFO)` up to 8 levels.
3. If the sender is a system relay (`lsboxd`, `lsd`, `launchd`,
   `NotificationCenter`, `usernoted`), has exited (`ESRCH`), or the walk
   finds nothing, use the last app other than Wend that became active
   before the event (tracked with
   `NSWorkspace.didActivateApplicationNotification`), marked
   `confidence: low`; on a cold launch there is none, and the source is
   unknown. The frontmost app at arrival cannot be used: LaunchServices
   activates Wend with the event. Rules match low-confidence sources only
   with `sourceConfidence: "any"`.
4. Verified to resolve directly, with high confidence: Slack, Telegram
   Desktop, Calendar, Notes, a third-party mail client, and a terminal
   running `open` while `open` is still alive (the walk reaches the
   terminal in 4–5 levels). Not verified: Apple Mail, notification clicks.

### 3.3 Modifiers

Read at event arrival with `CGEventSource.flagsState(.combinedSessionState)`;
it agreed with `NSEvent.modifierFlags` on every event of the spike. Option
is reserved: held, it always opens the picker. Rules may use `shift`,
`command` and `control`. Not every source sends an Option-click: Slack,
Calendar notes and Notes do; Telegram Desktop opens nothing on
Option-click.

## 4. Config

### 4.1 File

`~/.config/wend/wend.json5`, written by hand; `wend init` creates a starter
file with discovered browsers when none exists. Decoded with
`JSONDecoder.allowsJSON5` (comments, trailing commas, unquoted keys; no
dependency). Verified 2026-12-16 on Swift 6.4, macOS 27.2.1, with two
limits that shape the format:

- Duplicate object keys are silently collapsed. So `targets` and `rules`
  are arrays and ids are checked for duplicates; a key repeated inside one
  object is a known, documented blind spot.
- Syntax errors come with line and column. Semantic errors are reported by
  path and rule name (`rules[3] "Acme tools": open "acme2" is not a
  target`), not by line.

Unknown keys are errors, not warnings: a typo like `hots` would otherwise
make a rule match everything. The file is watched; a change reloads within
1 s. An invalid file keeps the last good version active and the menu bar
item shows the error. With no file at all, Wend works with
`unmatched: "ask"` and the stored previous default browser as fallback.

```json5
{
  version: 1,
  fallback: "helium",            // target id; never Wend itself
  unmatched: "ask",              // "ask" | target id
  clean: { tracking: true },     // §5.1
  slackWorkspaces: [             // optional; adds to or overrides §6.2
    { domain: "northwind-team", id: "T0NORTHWND" },
  ],

  targets: [
    { id: "acme",      browser: "com.google.Chrome", profile: "Profile 2" },
    { id: "northwind", browser: "com.google.Chrome", profile: "Profile 3" },
    { id: "helium",    browser: "net.imput.helium" },
    { id: "slack",     app: "com.tinyspeck.slackmacgap", rewrite: "slack", else: "helium" },
    { id: "telegram",  app: "com.tdesktop.Telegram", rewrite: "telegram", else: "helium" },
  ],

  rules: [
    { name: "Slack", host: "*.slack.com", open: "slack" },
    { name: "Acme tools", host: ["*.acme.atlassian.net", "gitlab.acme.io"], open: "acme" },
    { name: "Acme GitHub", host: "github.com", path: "/acme-inc/**", open: "acme" },
    { name: "Meet", host: "meet.google.com", open: "ask" },
    { name: "Local dev", host: ["localhost", "127.0.0.1"], open: "helium" },
  ],
}
```

#### Settings managed by Wend

The app writes `~/.config/wend/rules.ui.json5` atomically after validation.
This file may exist on its own. When both files exist, manual rules run
first, then UI rules in the displayed order. Explicit UI choices for
fallback, unmatched behaviour and tracking override their manual defaults.
A UI profile can style a manual target or add a new browser destination.
The app never rewrites `wend.json5`. Save conflicts require a refresh.
Only the owner's choices are written: a discovered profile is saved once
it is edited, reordered or used by a rule, and a fallback once it is picked.
When unmatched links follow the manual fallback, they follow a fallback
picked in Settings. Turning the picker off explicitly selects the fallback for unmatched links.
If a manual edit makes the saved rules incompatible, reload keeps the last
working pair and reports the error. If the settings file cannot be merged at launch, the
manual file routes alone and the menu shows the error.
CLI commands use both files unless given a specific `--config` file.

### 4.2 Matching

- A rule matches when every condition it names matches (AND); a list
  inside one condition matches any element (OR).
- `host`: exact, or `*.example.com`, which matches `example.com` and any
  subdomain on a label boundary (`notexample.com` and
  `example.com.evil.io` do not match); an IPv6 literal in brackets
  (`[::1]`). Compared after §3.1 normalisation.
- `path`: glob, `*` within one segment, `**` across segments; `/x/**` also
  matches `/x`. Compared after resolving dot segments as browsers do
  (`/acme/../northwind` is `/northwind`; `%2e` counts as `.`), with the
  rule and the link in one spelling: non-ASCII and other characters a path
  cannot hold are percent-encoded, hex digits are uppercase, and encoded
  unreserved characters are decoded. So `/проєкт/**`, `/%7Ekate` and
  `/%d0%bf` match `/%D0%BF%D1%80…`, `/~kate` and `/%D0%BF`. `%2F` stays
  encoded and is not a segment boundary; case matters. `query`: `key` or `key=value` present, compared on
  percent-encoded items.
- `from`: source bundle id (§3.2). `sourceConfidence`: `"high"` (default)
  or `"any"`. `modifiers`: `shift`, `command`, `control`.
- `open`: a target id or `"ask"`.
- Evaluation returns **all** matching rules in order; the first one
  decides, the rest seed the picker order (§7.1) and `wend explain`.
- No regex and no scripting in plan 1.

## 5. Targets

### 5.1 Cleaning

Before matching, remove `utm_*`, `fbclid`, `gclid`, `dclid`, `msclkid`,
`mc_eid`, `igshid`, and `si` on `youtube.com`, `youtu.be` and
`open.spotify.com`. Edit the received text itself (from the first `?` to
the `#`), not decoded query items, so `%2B` stays `%2B`. Never touch any
other parameter, their order, or the fragment. Off with `clean.tracking: false`.

### 5.2 Kinds

| Kind | Handoff |
|---|---|
| `browser`, no profile | `NSWorkspace.open([url], withApplicationAt:configuration:)` |
| Chromium `browser` + `profile`, browser not running | `NSWorkspace.openApplication(at:configuration:)` with `arguments: ["--profile-directory=<dir>", "--", url]`, so LaunchServices starts it and the browser stays its own responsible process for camera and microphone prompts. Never `posix_spawn` here: the browser would become Wend's child. |
| Chromium `browser` + `profile`, browser running | `posix_spawn` of `<app>/Contents/MacOS/<CFBundleExecutable>` with the same arguments; Chromium forwards them to the running instance and exits 0 within about 0.1 s. `openApplication` cannot be used here: it ignores the arguments of a running app. Default signal handling and an empty mask in the child (Wane lesson). |
| `app` | Apply `rewrite`; on success `NSWorkspace.open([rewritten], withApplicationAt:)`. If the rewrite does not apply, the original URL goes to `else` (default: the fallback). |

`profile` is the directory name from `Local State` (`Default`,
`Profile 2`), a single nonblank directory name (no slash, NUL, `.` or `..`), shown by its display name, and works with the browsers of
§6.1 (Chrome, Helium) only; on any other browser it is a config error. If discovery works and the
directory is not listed, the handoff fails before launch: Chromium
otherwise creates a new empty profile with its own window.

### 5.3 Rewrites

- **slack:** `https://<sub>.slack.com/archives/<id>` where `id` starts with
  `C`, `D` or `G` → `slack://channel?team=<T…>&id=<id>`. A permalink
  `/p<16 digits>` adds `message=<10 digits>.<6 digits>` (Slack highlights
  the message), and a `thread_ts` query is carried over (Slack opens the
  thread in the side panel). `app.slack.com/client/<T>/<id>` carries both
  ids. Both forms require a known team id (§6.2); unknown → `else`. Never guess a team id:
  Slack answers an unknown one by only coming to the front, with no error,
  so the handoff would look successful and the link would be lost.
- **telegram:** `t.me/<name>` → `tg://resolve?domain=<name>`, and
  `t.me/<name>/<n>` adds `&post=<n>`, where `<name>` matches
  `[A-Za-z][A-Za-z0-9_]{3,31}` and is not reserved (`s`, `c`, `share`,
  `addstickers`, `addemoji`, `addtheme`, `joinchat`, `proxy`, `socks`,
  `iv`, `login`, `invoice`, `boost`, `bg`, `confirmphone`, `setlanguage`).
  `t.me/+<hash>` (not all digits) and `t.me/joinchat/<hash>` →
  `tg://join?invite=<hash>`. `t.me/c/<id>/<n>` →
  `tg://privatepost?channel=<id>&post=<n>`. `t.me/+<digits>` (a phone
  number) and anything else → `else`, as is any `t.me` link with a query
  or fragment (`?start=` for bots, `?comment=`), which `tg://` would drop.
  Telegram Desktop recognises every form above.
- Zoom, Figma, Linear, Notion: not yet (§10).

### 5.4 Handoff result

- `NSWorkspace` calls: success is the completion handler without error.
- `posix_spawn` to a running Chromium: success is exit status 0 within 5 s;
  a non-zero status, a signal or a spawn error is a failure.
- A child still alive after 5 s is neither: it may be the browser itself,
  if it was not running after all, or it may hang. The result is
  uncertain. The child is left running and is always reaped once it exits.
- An uncertain result stops the chain: no `else`, no fallback, since they
  could open the link a second time. The link opens in the picker, which
  names the target that may have it (§7.1), so the owner can check, try it
  again, pick another or copy it. It is not added to Recent.
- A failure walks `else`, then the fallback, then the picker (§1.1). The
  chain adds no deadline of its own: a late `NSWorkspace` answer must never
  open the link a second time.
- The owner is notified whenever a handoff really failed and another
  target took the link, also when that target is reached through `else`.
  A rewrite that does not apply is a route, not a failure: no notice.

## 6. Discovery

### 6.1 Browsers and profiles

- Installed browsers: `NSWorkspace.urlsForApplications(toOpen:)` for an
  `https` URL, deduplicated by bundle id (prefer `/Applications`, then
  `~/Applications`), dropping paths under `/Volumes`, `Caches` and App
  Translocation, and Wend itself. On this Mac it also returns T3 Code and
  Playwright browsers; they are listed, since a target may be any app.
- Chromium profiles: `<Application Support>/<vendor dir>/Local State` →
  `profile.info_cache`. Vendor dirs: Chrome `Google/Chrome`, Helium
  `net.imput.helium`.
- Chrome's `Local State` returns `EPERM` to an unprivileged process on macOS
  27.2.1 (verified 2026-12-15; Helium's reads fine). Then the profile is
  written by hand in the config. Setup, Settings → Browsers and
  `wend doctor` show the reason and what to do. Full Disk Access
  fixes it, but for the ad-hoc signed build the grant is lost on every
  rebuild (the CDHash changes). Wend never requires it.

### 6.2 Slack workspaces

`~/Library/Application Support/Slack/storage/root-state.json` →
`workspaces`, an object keyed by team id, each value with `domain`, `id`
and `name` → `domain → id`. Readable without extra permissions
(verified 2026-12-15; ids start with `T`). Config `slackWorkspaces` adds or
overrides entries.

## 7. Interface

Quiet native look: system font, titles 15 pt, real app icons, profile
colour from `Local State` in a tinted well, one accent on the selected row,
colour only for state. No badges, no capitals. Screens are approved as a
mockup (plan 1, Task 10) before they are built.

### 7.1 Picker

Profile list (plan 4).
Non-activating `NSPanel` near the pointer (borderless, `canBecomeKey`, floating, follows the active Space, opaque
background), one column 330 pt wide, height that fits the content.

- Header: the source icon beside the host in 16 pt and a secondary line
  with the source name and path. Show "+N more" for queued links.
- Rows: profile initials in tinted circles with browser badges, ordinary
  app icons for other targets. Names in 15 pt, secondary text for fallback,
  ambiguous names and distinct app names. The selected row has an accent
  outline, its key and a branch action for creating a rule when available.
  Order: matching targets, fallback, separator, then other targets and
  discovered browsers.
- Footer: copy, rule, selection and Return hints adapted to the current mode.
- Pages: nine targets each, keys count from 1 on every page. "Copy link",
  when shown, is the first row of every page and takes no number. `←→` and
  the page controls turn the page and stop at the ends; the selection keeps
  its place, or takes the last row of a shorter page. `↑↓` continue onto the
  next or previous page. A page change under a resting pointer does not move
  the selection.
- Keys: `1–9` hand off; `↑↓` + `Return`; `←→` turn the page; `⌘C` copies the
  cleaned URL. There is no search: letters do nothing. `⌘R` or the row action opens a scope chooser for the host,
  a confirmed first folder or a trusted source app. Save opens the link once.
  A failed save keeps the link in the picker. `Esc` backs out or cancels.
  When a rule of `wend.json5` already matches the link, the chooser says so
  and offers no scope, because manual rules run first. A rule for a whole
  host is placed below that host's folder and source rules.
- `⌘C` and `⌘R` follow the letter the layout gives with ⌘ held, so they
  work on Cyrillic layouts and move with Dvorak and Colemak. Only when that
  is not a Latin letter does the physical key (C, R) decide.
- Option held: the same picker, no extra marking.
- Every handoff failed: an alert line above the header names what did not
  open it; the first row is "Copy link" (`⌘C`), then the targets.
- A handoff not confirmed (§5.4): an alert line says which target may have
  opened it and to check there first; the first row is "Copy link", then
  that target, even when it is hidden, then the others.
- Not a valid link (§3.1): an alert line with the reason, the received text
  as the header, and "Copy link" as the only row.
- Losing focus keeps the picker open. Esc or a click outside cancels without a handoff. The URL stays in memory as
  "Reopen last link" in the menu until the next link arrives or 10 minutes
  pass.

### 7.2 Menu bar

Template glyph: the SF Symbol `arrow.triangle.branch`; a config error adds
a red dot to it. A plain native menu:

- Reopen last link, with the host at the right (only while one is kept)
- Recent: the last five hosts and destinations, in memory only. Selecting
  one opens a rule draft. Nothing is saved until confirmed.
- Show picker for all links ›: For 15 minutes, For 1 hour, Resume automatic routing.
  While active the item shows the minutes left at the right.
- Settings… (`⌘,`)
- Quit Wend (`⌘Q`)

On a config error the menu starts with a red line `Config error:
<path in the config>`, the message and "The last good config is in use"
in grey, then Open config; the rest follows unchanged.

### 7.3 Settings window

Settings follow plan 5. The picker and Settings share profile initials, short names and colors. The Rules tab lists manual rules first. Persist only explicit rule conditions, never an incoming URL. A folder condition requires explicit confirmation without query or fragment.

General contains default browser, login, fallback and tracking settings.
Browsers controls names, visibility, order and profile colours. When a
browser's profiles could not be read (§6.1), Browsers and the first setup
step name the browser, the reason and what to do. Rules shows
manual rules read-only, editable UI rules, overlap warnings and a local
tester. Advanced keeps diagnostics collapsed. First launch without existing
configuration offers setup and a sample that never opens a real link.
Existing users can run setup from General.

## 8. CLI

`wend --help` or `wend -h` prints usage. `wend --version` prints the release version.

`wend`, a thin executable over `WendCore`; `bundle.sh --install` links it
into `~/.local/bin`.

- `wend test <url> [--from <bundle-id>] [--mod shift|command|control]
  [--config <path>]` → cleaned URL, deciding rule, target, rewritten URL,
  handoff plan. Hands off nothing.
- `wend explain …` → as `test`, plus every rule and why it did or did not
  match.
- `wend validate [--config <path>]` → errors as in §4.1; exit 1 on error.
- `wend profiles` → discovered browsers, profiles and Slack workspaces.
- `wend doctor` → default handler for both schemes and the stored previous
  one, access to §6 sources, config validity.
- `wend init` → writes a starter config if none exists (hard rule 6), with
  Slack and Telegram as commented targets and rules: setup and Settings
  list browsers only, so app targets are written by hand.
- `--json` on every command except `init`.

## 9. Packaging

SwiftPM, no Xcode project, no dependencies. `WendCore` (library), `wend`
(CLI), `WendApp` (AppKit app delegate, SwiftUI views), bundled by
`Scripts/bundle.sh` into `Wend.app` (`LSUIElement`, `dev.ndmik.wend`).
Source releases on GitHub and `ndmik-dev/homebrew-tap` build and sign locally
with an ad-hoc identity. No prebuilt or notarized download.

## 10. Later

- Calendar: EventKit lookup of the event holding a meeting URL, rules by
  calendar or account, "Next meeting → Join in …" in the menu.
- Zoom, Figma, Linear, Notion rewrites.
- Zen, Firefox (`profiles.ini`), Orion, Safari profiles.
- Browser extension (Native Messaging) for links clicked inside a browser.
- Focus filters, a hotkey to route the clipboard URL.
- Developer ID, notarization, Sparkle.
