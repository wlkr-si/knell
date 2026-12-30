# Mac updater

Knell updates through [WLKR.SI Release](https://wlkr.si/release/knell/desktop/stable.json). `knell-update` is a small [Blood](https://github.com/anomalyco/blood) program inside the app. It downloads, verifies, stages and swaps the app. The Mac app decides when each step may run.

| Folder | Contents |
| --- | --- |
| [release](release/ORIGIN.md) | The MIT-licensed Release v1 client, adapted from [Hex](https://github.com/anomalyco/hex) |
| [host](host) | WLKR.SI identities, receipt checks and downgrade refusal |
| [tool](tool/main.blood) | Knell's helper, including the restart and recovery |

## One update

1. **Check** runs only when a person or command asks. The helper reads the public feed and returns a decision and a receipt. Knell keeps the receipt and refuses an older feed later.
2. **Update** downloads the exact ZIP offered. The helper checks its size and SHA-256, audits the archive, then checks the bundle ID, version, Developer ID team and notarization. The verified copy waits beside the app.
3. **Restart** is refused while Knell is clicking, testing or counting down. Once accepted, the controls lock. The helper swaps the two app bundles in one step and waits for Knell to quit.
4. The new version reports that it opened. The helper then removes the old copy. If no report arrives in 30 seconds, the helper stops the new version, swaps the old app back and opens it.

**Cancel**, or quitting Knell, removes the download. If a swap cannot be confirmed or reversed, both copies are kept and Knell shows where the old one is.

## Which copies can update

Knell replaces itself only when it is signed by WLKR.SI, named `Knell.app`, owned by you and in `/Applications` or `~/Applications`. A copy installed by Homebrew shows its upgrade command. Any other copy links to the release.

## Commands

Run `/Applications/Knell.app/Contents/MacOS/Knell help`. The commands use a private socket in `~/Library/Application Support/Knell`. `describe` lists every error code. `skill` is a short guide for agents.

```sh
knell=/Applications/Knell.app/Contents/MacOS/Knell
"$knell" start
"$knell" update check --json
"$knell" update install --json
"$knell" update restart --json
"$knell" shot panel.png --theme dark
```

## Rehearse safely

Set `KNELL_HOME` to an empty folder and put a signed copy in its `Applications` folder. That copy keeps its settings, socket and update record there. With `KNELL_HOME` set, `KNELL_UPDATE_FEED=http://127.0.0.1:PORT/release` selects a local feed. Other addresses are ignored. The signature, notarization and downgrade checks still apply.
