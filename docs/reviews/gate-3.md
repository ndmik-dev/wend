# Review gate 3 — plan 2 (Settings, setup, picker rules)

Reviewed the uncommitted plan 2 work against `544b513`. Codex was out of usage, so the owner asked for
Claude Opus (two reviewers, high: WendCore and WendApp) and a re-check of the fixes by Gemini Neon.

| # | Finding | Result |
|---|---|---|
| 1 | A UI rule pointing at a missing target switched off the whole manual config on a fresh launch: every link fell to the no-file behaviour. | Fixed: with nothing merged yet, the manual file routes alone (`Plan2StoreTests`). |
| 2 | A fallback picked in Settings did not move unmatched links when the manual `unmatched` named the manual fallback. | Fixed in `Config.merging` (`Plan2MergeTests`). An `unmatched` target other than the fallback stays. |
| 3 | A folder typed with lowercase percent escapes would not match what browsers send. | Fixed: `RuleInput.folder` uppercases escapes. |
| 4 | The Settings tester said "Use fallback" when `unmatched` was another target. | Fixed: it names the target. |
| 5 | Any save wrote the fallback Settings had only computed for display; it later overrode the manual `fallback`. | Fixed: `Setup.persisted` writes a fallback only once picked (`Plan2PersistTests`). |
| 6 | The first save wrote every discovered browser and profile, and a copy of each manual target, filling the picker. | Fixed: `Setup.persisted` writes a profile only when saved before, edited, reordered or needed by a rule or the fallback. Setup still writes the whole list, which the owner ticks there. |
| 7 | A rule saved from the picker never applied when a manual rule matched the link, and a new host rule hid that host's folder rules. | Fixed: the chooser refuses with a message when `wend.json5` already matches (`Plan2PickerTests`); `UISettings.remembering` keeps a host rule below that host's folder and source rules (`Plan2RememberTests`). |
| 8 | The new main menu got ⌘ keys before the picker: ⌘Q would quit with a link pending. | Fixed: the panel takes every ⌘ key while shown (`Scripts/check-picker.sh`). |
| 9 | A picker that appears under a resting pointer moved the selection off the suggestion. | Fixed: hover counts only after the pointer moves. Not unit-tested (AppKit). |
| 10 | A Recent → rule draft is dropped while a Settings sheet is open. | Rejected: the open edit comes first; the sheet is brought to the front. |
| 11 | No "Rule saved · Opened in …" line with Undo after a save from the picker, unlike the mockup. | Rejected for now: the picker closes on save; the rule and Undo are in Settings › Rules. |
| 12 | Advanced named `wend.json5` and opened it when the error was in `rules.ui.json5`. | Fixed: it names and reveals the file with the error. |
| 13 | The Browsers edit sheet could stay blank when its profile disappeared on a reload. | Fixed: the sheet closes. |

Re-check of the fixes (Gemini Neon, high):

| # | Finding | Result |
|---|---|---|
| 14 | In the chooser that refuses a rule (no scopes), a digit key trapped on `1...0` and quit Wend with the link; `↑↓` cleared the message. | Fixed: the digit check has no range, scope selection ignores an empty list, the footer drops the `1–0` hint (`Plan2PickerTests`). |
| 15 | The manual-rule check used the evaluation made before a reload. | Fixed: it evaluates the link against the config the rows came from. |
| 16 | The tester counted manual rules from the file on disk while routing by the last good config, so labels could shift after a failed merge. | Fixed: the count comes from the config in effect. |
| 17 | `Setup.persisted` wrote the whole list when the picker appended a profile. | Fixed before the re-check landed (`profileAddedByThePickerIsWrittenWithoutTheRest`). |
| 18 | With no `wend.json5`, picking the fallback Settings already shows is a no-op. | Rejected: that browser is already the fallback in effect. |
| 19 | `remembering` can still misplace a rule next to a wildcard host rule or a deeper folder rule. | Rejected for now: Settings › Rules warns about covered rules and lets the owner reorder. |
| 20 | ⌘Q with the Settings window key quits while the picker holds a link. | Rejected: an explicit quit from another window, as with Quit in the menu before plan 2. |
