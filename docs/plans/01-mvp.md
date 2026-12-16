# Plan 1 — Wend MVP

> Execute task by task, in order. Tick each `- [ ]` step as you finish it;
> this file is the progress record. Read [AGENTS.md](../../AGENTS.md) first.

**Goal:** Wend is the default browser on the owner's Mac and routes every
clicked `http(s)` link by the config in SPEC §4: Chrome and Helium profiles,
Slack workspaces, Telegram, a keyboard picker when unsure, a menu bar item,
and a `wend` CLI that explains every decision.

**Architecture:** `WendCore` holds everything testable: URL validation,
cleaning, config decoding and validation, matching, rewrites, discovery
parsers, source resolution over an injected process table, the decision
pipeline, the handoff plan and the failure chain over an injected launcher.
`WendApp` is an AppKit app delegate with SwiftUI views: Apple Event
handler, real launcher, picker panel, menu bar. `wend` is a thin CLI over
`WendCore`.

**Tech:** Swift 6 language mode, macOS 14+, swift-testing, no dependencies.

**Spec:** [docs/SPEC.md](../SPEC.md).

## Global constraints

- All public types are `Sendable`. Time comes from an injected clock.
- Tests never read the owner's `~/Library/Application Support`, never
  launch a browser or app, and never change the default browser.
  Discovery tests read fixtures; handoff tests use a fake launcher.
- File locations come from a `Paths` value; tests pass temporary roots.
- Fixtures, spike notes and review notes use made-up names (Acme,
  Northwind, Kate). Real hosts, profiles and workspace ids never enter the
  repository.

## Review focus

1. Hostile and odd input: `javascript:`, `file:`, custom schemes, userinfo,
   IDN and punycode hosts, trailing dots, ports, uppercase hosts, URLs over
   32 KB, whitespace and newlines, a URL that looks like a flag
   (`--profile-directory=…`): none crash, none reach a process or
   `NSWorkspace` unvalidated, none match the wrong host rule. [Tasks 3, 4, 8]
2. `*.acme.com` never matches `notacme.com` or `acme.com.evil.io`. [Task 4]
3. Cleaning never removes `pwd`, `authuser`, OAuth `code`/`state`, keeps
   parameter order, percent-encoding and the fragment. [Task 3]
4. Config: missing, empty, invalid JSON5, unknown keys, a target pointing at
   Wend, a missing target, duplicate ids, an `else` cycle or chain longer
   than 3: a clear error (line or path), the last good config stays active,
   no crash. [Task 2]
5. Discovery files missing, `EPERM`, truncated, huge, with extra keys or a
   profile without a name: Wend degrades to manual entries and says so in
   `wend doctor`. Nothing outside SPEC §1.5 is decoded. [Task 6]
6. Handoff failures (app deleted, profile not listed, spawn error, non-zero
   exit, timeout): the else chain, then the fallback, then the picker;
   never silence, never a loop. [Task 8]
7. Nothing in logs, `UserDefaults`, notifications or the recent list
   contains a path, query or fragment. [Tasks 8, 12, 15]
8. Links arriving while the picker is open queue; links a rule decides
   still go through at once. [Tasks 8, 14]

## Tasks

### Task 1 — Package, empty app, platform spike

- [x] `Package.swift`: `WendCore` (library), `wend` and `WendApp`
  (executables), `WendCoreTests` with `Fixtures` as resources.
- [x] `WendApp`: AppKit app delegate, `LSUIElement`, `dev.ndmik.wend`,
  `http`/`https` in `CFBundleURLTypes`, a menu bar item with Quit.
  `Scripts/bundle.sh [--install]` modelled on Wane's; `--install` also
  links `wend` into `~/.local/bin`.
- [x] Spike in the installed app. Use only synthetic links
  (`https://example.com/wend-spike/<n>`, made-up Slack and Telegram ids
  where possible) and log source, modifiers and host to a file under
  `$TMPDIR`, outside the repository. Write the results under this step,
  with made-up names. Check:
  - default browser: both schemes, the system prompt (one or two),
    refusing it, reading the handlers back, whether `public.html` in
    `CFBundleDocumentTypes` is needed for System Settings;
  - the event on cold launch and while running; five links in one second;
  - sender PID and resolved bundle id for Slack, Telegram, Calendar (URL
    field and a link in notes), Mail, Notes, Terminal `open`, a notification
    click, and a link inside Chrome (expected: never reaches Wend);
  - Option held: `CGEventSource.flagsState` vs `NSEvent.modifierFlags`
    from Slack, Telegram and Calendar;
  - Chrome and Helium with `--profile-directory`: browser closed
    (`openApplication` with arguments), running in another profile, running
    in the same profile (`posix_spawn` of the executable); exit status and
    time; one tab, no extra window; whether `--` before the URL works; a
    directory that does not exist (does it create a profile?); whether a
    Meet tab opened on a cold launch asks for the camera as Chrome, not
    Wend;
  - `slack://channel?team=…&id=…` for `C`, `D`, `G` ids, with `message=`
    and `thread_ts`;
  - each Telegram form of SPEC §5.3 on Telegram Desktop;
  - Chrome `Local State` with Full Disk Access granted, and after a
    rebuild and re-sign;
  - a notification from the ad-hoc signed `LSUIElement` build.

  **Results (2026-12-16, macOS 27.2.1, ad-hoc signed build):**
  - Default browser: one system prompt per scheme. Declining the `http`
    prompt (`userCanceledErr`) and accepting the `https` one still left
    both handlers on Wend when read back. `public.html` in
    `CFBundleDocumentTypes` is not needed to become default (set without
    it). System Settings → Default web browser does not list Wend with or
    without `public.html`, and with or without `LSUIElement`; every listed
    browser has a Team ID, so the ad-hoc signature is the likely cause
    (hypothesis, recheck with Developer ID). LaunchServices still flags
    Wend `web-browser`.
  - Events: the handler installed in `applicationWillFinishLaunching`
    receives the cold-launch event before `didFinishLaunching`; five links
    in one launch and five within a second while running all arrive, in
    the order the senders sent them.
  - Source: `keySenderPIDAttr` and the audit token PID agree. They resolve
    straight to the app (no helper) for Slack, Telegram Desktop, Calendar
    (URL field and notes), Notes and a third-party mail client; Apple Mail
    was not tested. Terminal `open`: the sender is `open`; while it lives,
    the parent walk reaches the terminal app in 4–5 levels; when it has
    already exited (cold launch) `proc_pidinfo` gives `ESRCH`. The
    frontmost app at event arrival is always Wend itself, also for real
    clicks: LaunchServices activates Wend with the event. A notification
    click and a link inside Chrome were not tested.
  - Option: `CGEventSource.flagsState(.combinedSessionState)`,
    `.hidSystemState` and `NSEvent.modifierFlags` agreed on every event.
    Option-clicks reach Wend from Slack, Calendar notes and Notes. Telegram
    Desktop does not open a link on Option-click at all. Calendar URL field
    with Option: not tested.
  - Chromium handoff, Chrome and Helium alike:
    - not running: `openApplication` with
      `["--profile-directory=<dir>", url]` opens one tab in that profile's
      window; the browser's parent is launchd and it is its own responsible
      process, so camera and microphone prompts belong to the browser (the
      Meet prompt itself was not tried);
    - running: `posix_spawn` of the executable prints "Opening in existing
      browser session.", exits 0 in 100–120 ms and opens one tab in the
      requested profile's window, also when another profile's window is in
      front; no extra window;
    - running: `openApplication` with arguments only activates the browser
      and ignores the URL;
    - not running: `posix_spawn` makes the browser Wend's child (Wend is
      its responsible process) and the child never exits within 5 s;
    - `--` before the URL works, cold through LaunchServices arguments
      too (checked on Helium with `open --args`);
    - running with no window open: the executable opens a new window with
      the one tab and exits 0 (Helium);
    - a profile directory that does not exist is created as a new profile,
      with its own window.
  - Slack (`slack://channel?team=<T>&id=<id>`): `D` and `G` ids open the
    conversation (`C` not tried; same form). `message=<10>.<6>` opens and
    highlights the message; adding `thread_ts=<10>.<6>` opens the thread in
    the side panel. An unknown team id only brings Slack to the front, with
    no error: the handoff looks successful while the link is lost.
  - Telegram Desktop: `tg://resolve?domain=`, `&post=`, `tg://join?invite=`
    and `tg://privatepost?channel=&post=` are all recognised (made-up
    invite and private post show Telegram's own "invalid" message).
  - Slack `root-state.json`: `workspaces` is an object keyed by team id,
    not an array; each value has `domain`, `id`, `name`.
  - Chrome `Local State`: `EPERM` without Full Disk Access; readable with
    it; the grant is lost on every rebuild (the ad-hoc CDHash changes).
    Helium's is readable without it.
  - Notification: posted and shown from the ad-hoc `LSUIElement` build once
    the owner allowed it in the system prompt.
- [x] Correct SPEC §3, §5, §6 from the findings; delete the spike logging.
- [x] Restore the previous default browser at the end of the spike.

### Task 2 — Config

- [x] Types for SPEC §4.1; JSON5 decoding; unknown keys rejected;
  validation of ids, targets, self-targeting and `else` chains; errors as
  in §4.1.
- [x] `ConfigStore`: load, keep the last good config, expose the error;
  behaviour with no file.
- [x] Starter config for `wend init` from discovered browsers.
- [x] Tests: the SPEC example decodes; review focus 4.

### Task 3 — URL validation and cleaning

- [x] SPEC §3.1 validation and normalisation; §5.1 cleaning on
  percent-encoded items.
- [x] Tests: review focus 1 (validation part) and 3.

### Task 4 — Matching and explain

- [x] SPEC §4.2 conditions; Option forces `ask`; evaluation returns all
  matches with reasons for the misses.
- [x] Tests: review focus 2, globs, AND/OR, `sourceConfidence`.

### Task 5 — Source resolution

- [x] SPEC §3.2 over an injected process table and frontmost snapshot,
  shaped by the spike's findings.
- [x] Tests: helper without bundle id, each system relay, exited sender,
  a parent loop, depth limit.

### Task 6 — Discovery

- [x] Chromium `Local State` and Slack `root-state.json` parsers (SPEC
  §1.5 fields only); browser list with §6.1 filtering over an injected
  lookup.
- [x] Tests: review focus 5 with fixtures.

### Task 7 — Rewrites

- [x] SPEC §5.3 slack and telegram, as far as the spike confirmed them;
  each returns `nil` when it does not apply.
- [x] Tests: every form, and near misses (`slack.com` pages, reserved
  Telegram paths, `t.me/+<digits>`).

### Task 8 — Pipeline and handoff chain

- [x] `HandoffPlan` per SPEC §5.2; the pipeline of §2; the failure chain of
  §1.1 and §5.4 over a `Launcher` protocol; the picker queue of §3.1 as
  state.
- [x] Tests with a fake launcher: async success and failure, timeout, each
  step of the chain, queueing; review focus 1 (flag-looking URL), 6, 7, 8.

### Task 9 — CLI

- [x] `wend test`, `explain`, `validate`, `profiles`, `doctor`, `init`,
  `--json`, `--config` (SPEC §8).
- [x] Tests: golden output of `test` and `explain` on the SPEC example.

> **Codex review gate 1** — Tasks 2–9. Done: [gate-1](../reviews/gate-1.md).

### Task 10 — Design gate: mockups

- [x] `mockups/wend.html`: picker and menu in 2–3 directions, made-up
  clients, light and dark, per the owner's UI taste notes. Screenshots with
  `ui-shots.py`, a critique by a model of another family, then the owner
  picks one. Correct SPEC §7 from the choice.
  Done: the owner picked A · List and the Branch glyph; critique by
  Gemini and Codex (both chose A), merged into the mockup.

### Task 11 — App: event capture

- [x] The Apple Event handler (SPEC §3.1), source capture with the real
  process table, modifiers as the spike decided; events feed the `WendCore`
  pipeline.

### Task 12 — App: launcher

- [x] The real `Launcher`: `NSWorkspace` calls and `posix_spawn` per §5.2,
  results per §5.4; notification when the fallback was used (host only).

### Task 13 — App: config reload

- [x] File watch with atomic-save handling (editors replace the file);
  reload within 1 s; error state to the menu bar.
  Done as a poll of one `stat` (device, inode, size, mtime, ctime) every
  0.5 s: a replaced file changes the inode, so nothing needs re-arming.
- [x] Test: atomic replacement, delete and recreate, invalid then valid.

### Task 14 — Picker

- [x] SPEC §7.1 in the approved direction: ordering, keys, `⌘R` rule
  snippet, queue, cancel and "Reopen last link".
- [x] Opaque background under the material and height that fits the
  content (Wane popover lessons).
  Done as an opaque `windowBackgroundColor` fill with no material: under
  an opaque fill a material shows nothing. Checked in the installed app
  (window captures, keys sent through System Events): ordering, filter,
  `⌘R`, `⌘C`, `Esc`, the queue with "+1 more", the failed-handoff and
  invalid-link states, and the height following the rows with the top edge
  kept.
- [x] Tests on the picker state model: ordering, filtering, queue,
  cancel.

### Task 15 — Menu bar

- [x] SPEC §7.2, including "Set as default browser" and "Open at login".
- [x] Tests on the menu state model: recent list holds hosts only, reopen
  expiry.

  Reopen expiry is tested with the picker (`ReopenSlotTests`). Not yet
  seen live: the menu itself (System Events cannot reach the status item
  here), "Set as default browser" and "Open at login"; both change the
  owner's system and wait for the owner.

> **Codex review gate 2** — Tasks 11–15. Done: [gate-2](../reviews/gate-2.md).

### Task 16 — Live check

- [ ] The installed build is the default browser for a day of real work.
  Record misses in `docs/reviews/live-1.md` as kind of link, source,
  expected and actual, with made-up names only. Fix each or move it to
  plan 2.
