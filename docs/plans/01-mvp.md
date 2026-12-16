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

- [ ] `Package.swift`: `WendCore` (library), `wend` and `WendApp`
  (executables), `WendCoreTests` with `Fixtures` as resources.
- [ ] `WendApp`: AppKit app delegate, `LSUIElement`, `dev.ndmik.wend`,
  `http`/`https` in `CFBundleURLTypes`, a menu bar item with Quit.
  `Scripts/bundle.sh [--install]` modelled on Wane's; `--install` also
  links `wend` into `~/.local/bin`.
- [ ] Spike in the installed app. Use only synthetic links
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
- [ ] Correct SPEC §3, §5, §6 from the findings; delete the spike logging.
- [ ] Restore the previous default browser at the end of the spike.

### Task 2 — Config

- [ ] Types for SPEC §4.1; JSON5 decoding; unknown keys rejected;
  validation of ids, targets, self-targeting and `else` chains; errors as
  in §4.1.
- [ ] `ConfigStore`: load, keep the last good config, expose the error;
  behaviour with no file.
- [ ] Starter config for `wend init` from discovered browsers.
- [ ] Tests: the SPEC example decodes; review focus 4.

### Task 3 — URL validation and cleaning

- [ ] SPEC §3.1 validation and normalisation; §5.1 cleaning on
  percent-encoded items.
- [ ] Tests: review focus 1 (validation part) and 3.

### Task 4 — Matching and explain

- [ ] SPEC §4.2 conditions; Option forces `ask`; evaluation returns all
  matches with reasons for the misses.
- [ ] Tests: review focus 2, globs, AND/OR, `sourceConfidence`.

### Task 5 — Source resolution

- [ ] SPEC §3.2 over an injected process table and frontmost snapshot,
  shaped by the spike's findings.
- [ ] Tests: helper without bundle id, each system relay, exited sender,
  a parent loop, depth limit.

### Task 6 — Discovery

- [ ] Chromium `Local State` and Slack `root-state.json` parsers (SPEC
  §1.5 fields only); browser list with §6.1 filtering over an injected
  lookup.
- [ ] Tests: review focus 5 with fixtures.

### Task 7 — Rewrites

- [ ] SPEC §5.3 slack and telegram, as far as the spike confirmed them;
  each returns `nil` when it does not apply.
- [ ] Tests: every form, and near misses (`slack.com` pages, reserved
  Telegram paths, `t.me/+<digits>`).

### Task 8 — Pipeline and handoff chain

- [ ] `HandoffPlan` per SPEC §5.2; the pipeline of §2; the failure chain of
  §1.1 and §5.4 over a `Launcher` protocol; the picker queue of §3.1 as
  state.
- [ ] Tests with a fake launcher: async success and failure, timeout, each
  step of the chain, queueing; review focus 1 (flag-looking URL), 6, 7, 8.

### Task 9 — CLI

- [ ] `wend test`, `explain`, `validate`, `profiles`, `doctor`, `init`,
  `--json`, `--config` (SPEC §8).
- [ ] Tests: golden output of `test` and `explain` on the SPEC example.

> **Codex review gate 1** — Tasks 2–9.

### Task 10 — Design gate: mockups

- [ ] `mockups/wend.html`: picker and menu in 2–3 directions, made-up
  clients, light and dark, per the owner's UI taste notes. Screenshots with
  `ui-shots.py`, a critique by a model of another family, then the owner
  picks one. Correct SPEC §7 from the choice.

### Task 11 — App: event capture

- [ ] The Apple Event handler (SPEC §3.1), source capture with the real
  process table, modifiers as the spike decided; events feed the `WendCore`
  pipeline.

### Task 12 — App: launcher

- [ ] The real `Launcher`: `NSWorkspace` calls and `posix_spawn` per §5.2,
  results per §5.4; notification when the fallback was used (host only).

### Task 13 — App: config reload

- [ ] File watch with atomic-save handling (editors replace the file);
  reload within 1 s; error state to the menu bar.
- [ ] Test: atomic replacement, delete and recreate, invalid then valid.

### Task 14 — Picker

- [ ] SPEC §7.1 in the approved direction: ordering, keys, `⌘R` rule
  snippet, queue, cancel and "Reopen last link".
- [ ] Opaque background under the material and height that fits the
  content (Wane popover lessons).
- [ ] Tests on the picker state model: ordering, filtering, queue,
  cancel.

### Task 15 — Menu bar

- [ ] SPEC §7.2, including "Set as default browser" and "Open at login".
- [ ] Tests on the menu state model: recent list holds hosts only, reopen
  expiry.

> **Codex review gate 2** — Tasks 11–15.

### Task 16 — Live check

- [ ] The installed build is the default browser for a day of real work.
  Record misses in `docs/reviews/live-1.md` as kind of link, source,
  expected and actual, with made-up names only. Fix each or move it to
  plan 2.
