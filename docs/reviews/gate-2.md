# Codex review gate 2 — Tasks 11–15

Reviewed `16d3bd2..4e24805` (Codex, gpt-6.2-sol, high).

| # | Finding | Result |
|---|---|---|
| 1 | A queued or reopened link whose evaluation came from an older config indexes the new `rules` with old indexes and crashes the picker. | Fixed: a matched rule counts only if it is still at its index under the same name (`PickerReloadTests`). |
| 2 | A config error quotes the bad value; a URL pasted into `host` reached the unified log as `.public` (hard rule 4). | Fixed: the log carries only where each problem is (`ConfigError.logLine`, `ConfigErrorLogTests`); the menu still shows the message. |
| 3 | A Chromium started by someone else between the running check and `openApplication` ignores the arguments, and the completion still reads as success. | Fixed: when the returned app was launched before the call, the launcher goes the running-browser way (`posix_spawn`). Not unit-tested (AppKit). |
| 4 | Editing a target while the picker is open sends the chosen row to the new definition, not the one shown. | Fixed: the picker state keeps the config its rows came from, and a choice is handed off by it. |
| 5 | Picking a discovered browser added a target with the bundle id as its id; a config target with that id won the lookup and opened a profile instead. | Fixed: `Config.addingPickedBrowser` gives an id no target uses (`PickerReloadTests`). |
| 6 | Discovery was read only at launch and on config change, so a profile deleted since then passed the "listed" check and Chromium recreated it empty. | Fixed: discovery is read again before each handoff (about 10 ms). |
| 7 | A link whose handoff fails slowly queues in the picker after a later link that needed the picker at once. | Rejected: the first link needs the picker only once its handoff has failed, so it queues from then; both links are shown, none is lost. |
