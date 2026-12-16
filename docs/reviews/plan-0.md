# Review 0 — spec and plan, before code (2026-12-16)

Reviewers: Codex (gpt-6.3-astra, low) and Gemini 4 Neon, each on its own.
Verdict of both: not ready to code before these fixes.

| Finding | By | Outcome |
|---|---|---|
| A successful spawn does not prove the tab opened; missing profile unchecked | both | fixed: §5.4 defines handoff success; spike checks a missing profile |
| Cold launch by executable makes the browser Wend's child (TCC prompts, exit checks) | Gemini | fixed: `openApplication` when not running, `posix_spawn` only when running; spike checks the camera prompt |
| `Process` vs `posix_spawn` contradiction | both | fixed: §5.2 |
| Non-http schemes passed to `NSWorkspace` bypass validation | both | fixed: dropped, §3.1 |
| Spike log and live report with real URLs break hard rules | both | fixed: synthetic links, `$TMPDIR`, made-up names |
| Profile colour read while rule 5 allows names only | both | fixed: rule 5 allows `profile_highlight_color` |
| JSON5 decoder collapses duplicate keys, no semantic line numbers | both, verified | fixed: arrays with ids, errors by path |
| Unknown keys both warning and error | Codex | fixed: errors |
| Learned rules never win after an explicit `ask`; append breaks JSON5 | both | fixed: cut; picker copies a rule snippet (`⌘R`) |
| No behaviour without config, for `else` cycles, for queued pickers | both | fixed: §3.1, §4.1, rule 2 |
| Cancel vs losing focus contradiction | Codex | fixed: both drop, both reopenable |
| "Reveal diagnostics" has no source | both | fixed: removed; `wend doctor` |
| Sender of `open(1)` may have exited; relays missing | Gemini | fixed: §3.2, no promise for any source |
| `NSEvent.modifierFlags` may be stale | Gemini | spike: compare with `CGEventSource.flagsState` |
| Option override shadows `modifiers: option` | Gemini | fixed: Option reserved |
| `urlsForApplications` returns duplicates and non-browsers | Gemini, verified | fixed: §6.1 filtering |
| Ad-hoc re-sign may reset Full Disk Access | Gemini | spike |
| Slack `D`/`G` ids, dot timestamp, `thread_ts` | Gemini | fixed in §5.3, gated by spike |
| Telegram `+<digits>` is a phone, reserved paths, `t.me/c/` | both | fixed: §5.3 |
| `%2B` decoded by `queryItems` | Gemini | fixed: percent-encoded items |
| Zoom untestable here | both | cut to plan 2 |
| `wend test --config` for unsaved variants | Codex | added |
| Picker order needs all matches | Gemini | fixed: evaluation returns all matches |
| Split app task, fake launcher tests, gate 1 before mockups | both | fixed: Tasks 8, 10–13 |
| `public.html` document type, notifications from ad-hoc build | Gemini | spike |
| Launch at login, CLI install | Gemini | added: menu toggle, `bundle.sh --install` |
