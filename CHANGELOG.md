# Changelog

## 0.3.0 · 2026-12-26

- Pick a profile by its initials, color and browser icon. Long names keep more room for the part that distinguishes them.
- Press 1–9 to open a link. Left and right arrows replace typing to filter when there are more than nine destinations.
- Preview profile changes and rule destinations in Settings. Test links locally and see manual rules in the order they run.
- Editing a profile preserves long names and warns if the profile changed on disk.

## 0.2.1 · 2026-12-25

- ⌘C and ⌘R in the picker work on Cyrillic and other non-Latin layouts.
- A browser that is slow to start no longer gets the link twice. The picker comes back and names the target that may already have it.
- Rules match paths with non-Latin and encoded characters. Links keep their escapes exactly as received.
- Setup and Settings say why Chrome profiles are missing and how to add them by hand.
- `wend init` writes Slack and Telegram as commented examples.

## 0.2.0 · 2026-12-20

- Choose profiles and try a sample link during setup.
- Press ⌘R to remember a destination for a host, folder or source app.
- Rename and reorder profiles in Settings. Test a rule without opening a browser.
- Keep manual rules first and store changes from Settings in a separate file.

## 0.1.0 · 2026-12-19

- Route links by host, path, source app and modifier keys to browsers, Chrome and Helium profiles, Slack or Telegram.
- Choose a destination with one key. The picker stays open if another app takes focus while you decide.
- Copy a rule with ⌘R, then preview it with `wend explain` before opening a link.
- Install from source with Homebrew on macOS 14+ and Swift 6.
