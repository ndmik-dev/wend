# Live check · December 16–19, 2026

The owner reported one miss during daily use as the default browser.

| Link | Source | Expected | Observed | Resolution |
| --- | --- | --- | --- | --- |
| Meeting invitation | Calendar app starting a recorder | Choose a browser profile | Picker disappeared as the recorder opened | Focus loss no longer cancels. Esc and outside clicks still cancel. |

`Scripts/check-picker.sh` reproduced dismissal on a key-window change and now checks that the panel survives and an outside click keeps the link available to reopen. The live meeting and recorder were not replayed.
