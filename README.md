<p align="center"><img src="docs/images/icon.png" width="80" alt=""></p>

<h1 align="center">Wend</h1>

<p align="center">
  Open links in the right browser profile on macOS.<br>
  One key for a choice. One rule to skip it next time.
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/picker-dark.png">
    <img src="docs/images/wend.gif" width="330" alt="Selecting Personal and choosing whether to remember a GitHub folder, the site or links from Slack. Sample data.">
  </picture>
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#rules">Rules</a> · <a href="#cli">CLI</a> · <a href="https://ndmik.dev/apps/wend/">Website</a>
</p>

**Joining a call with the wrong Google account?** Pick a Chrome or Helium profile where you clicked the link. Wend can also open a browser directly. With a few lines in its config file, it sends Slack links to their workspace and `t.me` links to Telegram.

## Install

Requires macOS 14+ and Swift 6. Homebrew builds and signs Wend locally.

```sh
brew install ndmik-dev/tap/wend
wend-install
```

Choose your profiles in setup and set Wend as your default browser. Wend asks when no rule matches. Hold **Option** while opening a link to choose even when a rule matches.

To update, run `brew upgrade wend` and then `wend-install`. To remove Wend, first switch your default browser back in System Settings, then quit Wend, trash the app and run `brew uninstall wend`.

**Chrome profiles missing?** Recent macOS (seen on 27.2) blocks other apps from reading Chrome's profile list, so setup shows Chrome without its profiles and says why. Write them in the [config file](docs/setup.md#missing-a-profile), or give Wend Full Disk Access. macOS drops that grant with each update of Wend, because Wend is signed on your Mac. Helium profiles are not affected.

## Rules

Select a profile and press **⌘R**. Remember just one folder, the whole site or links from the current app when available. Check the result in **Settings → Rules** without opening a browser. [Try your first rule](docs/setup.md)

Press **1–9** to open, or use **↑ ↓** and **Return**. With more than nine targets, **← →** turn the page. **⌘C** copies the link. **Esc** cancels. You can reopen a cancelled link from the menu for ten minutes or until the next link arrives.

Prefer a config file? Run `wend init` to create `~/.config/wend/wend.json5`. For example, with a target named `acme`, add this to `rules`:

```json5
{ name: "Acme meetings", host: ["meet.acme.io"], open: "acme" }
```

Slack and Telegram work only through this file: setup and Settings list browsers. `wend init` writes both as commented lines. Uncomment a target and its rule.

Manual rules run first. First match wins. Edits reload automatically. [Full config example](docs/SPEC.md#41-file)

## CLI

```sh
wend profiles                        # find profile directories and bundle IDs
wend validate                        # check the config
wend test https://meet.acme.io/room  # preview the destination without opening it
wend explain https://meet.acme.io/room --from com.apple.iCal
wend doctor                          # check browser registration and discovery
```

## Privacy

Wend makes no network requests. It reads browser profile names and colours and Slack workspace metadata. The recent list shows hosts and destinations. Full links stay out of logs and notifications.

## Build from source

```sh
swift test
Scripts/bundle.sh --install
```

On first launch, choose your profiles and fallback in setup. Existing users can run setup again from **Settings → General**.

The installer copies Wend to Applications and links the CLI in `~/.local/bin`. Neither installer changes your default browser.

[Changelog](CHANGELOG.md) · [How routing works](docs/SPEC.md) · [Report a bug](https://github.com/ndmik-dev/wend/issues/new?template=bug.yml) · [MIT](LICENSE)
