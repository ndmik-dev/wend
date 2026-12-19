# Wend 0.2 release review

## Verified locally

- The synthetic default duplicated a browser after setup or a rename. Covered by two picker tests, including a manual target named `default`.
- General and new rule drafts used the synthetic ID before setup. They now use the same selection as setup.
- The last picker hint clipped at 330 pt. Both appearances now use the shorter hint from SPEC §7.1.
- The rule tester styled its placeholder as a live link. The placeholder now uses verbatim text.
- A sample choice said a browser opened. Setup now describes what would happen.
- The native picker probe covers folder confirmation, a failed save and retry, with one delivery callback.
- A temporary install of the signed 0.1.0 bundle survived a simulated launch failure and upgraded to 0.2.0. The open command was stubbed.
- The README distinguishes the released Homebrew version from the source build. The demo uses sample data.

## Routing review

- Fixed. After skipped setup, new picker rules and Recent drafts identify the actual browser. A manual target named `default` retains its meaning. Previously saved synthetic references cannot be reliably migrated without the original browser identity.
- Retained. If a manual edit invalidates saved rules, reload keeps the last working pair as required by plan 2 and tested by `manualEditThatBreaksSettingsKeepsBoth`. Cold start has no previous pair and uses the manual file alone. SPEC §4.1 now states both cases.
- Clarified. Explicitly disabling the picker selects the fallback per SPEC §4.1. General now names an existing distinct manual destination and explains the effect of toggling.

## Live checks

- The installed app showed a readable selected sidebar label. The black selection was confined to offscreen rendering.
- With Wend already the default browser, a loopback link opened the picker. A keyboard selection delivered the request to the local server. Both config files retained their original hashes.
- Default browser registration was left unchanged. Switching the system default and restoring it were not exercised.
