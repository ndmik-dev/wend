# Your first rule

In Wend 0.2, choose the browsers and profiles you want in the picker. A browser row leaves the profile choice to that browser. A named profile opens that profile directly.

Choose **Show the picker** for unfamiliar links. Pick a fallback browser in case a destination fails, then set Wend as your default browser. The sample at the end of setup stays inside Wend.

Already using Wend? Open **Settings → General → Run Setup Again**. Your manual rules still run first.

## Keep work and personal links separate

Say you want GitHub projects under `github.com/acme` to open in your Acme profile.

1. Hold **Option** and click a link to `github.com/acme/design`.
2. Type **acm** to narrow the list. With Acme selected, press **⌘R**.
3. Choose **Only github.com/acme/…**. Confirm the folder with **Save and open**.

Wend saves the host and folder. The rest of the path, query and fragment stay out of the rule. Choosing **All of github.com** would include personal projects too.

## Check the result

In **Settings → Rules**, test `https://github.com/acme/design` and `https://github.com/example/design`. Only the first should match your new rule. Testing opens neither link.

Rules run from top to bottom. Wend reads manual rules from `~/.config/wend/wend.json5` first, then the rules in `~/.config/wend/rules.ui.json5`. Edit the latter in Settings. If a manual rule already matches, change it in the manual file.

## Missing a profile?

Check **Settings → Browsers** for hidden profiles. If macOS blocks a browser's profile list, the reason is shown there and in setup. Recent macOS does this for Chrome.

You can still use the profiles. Open `chrome://version` in the profile you want and note the last part of **Profile Path**, such as `Profile 2`. Run `wend init` if you have no config file, then add a target to `~/.config/wend/wend.json5`:

```json5
{ id: "acme", browser: "com.google.Chrome", profile: "Profile 2" },
```

It appears in the picker and in Settings. Full Disk Access also unblocks discovery, but macOS drops it with each update of Wend.

Run `wend doctor` for details. Keep its output private.
