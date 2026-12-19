# Knell

[![Part of WLKR.SI](https://wlkr.si/badge.svg)](https://wlkr.si)

A small, native auto clicker for Mac. Point at a target and press **Control + Shift + Space** to start. Press it again to stop.

[Knell for Mac](https://wlkr.si/knell) · [Releases](https://github.com/wlkr-si/knell/releases) · [Build from source](#build-on-mac)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/knell-dark.png">
  <img src="docs/knell-light.png" alt="Knell after a local test of ten left clicks at ten clicks per second" width="408">
</picture>

## Install and update

Knell runs on Apple silicon Macs with macOS 15 or later. Both installation methods use the same app, signed with Developer ID and notarized by Apple.

**[Download for Mac](https://wlkr.si/knell)**, open the disk image and drag **Knell** into **Applications**. You can also install from the [WLKR.SI Homebrew tap](https://github.com/wlkr-si/homebrew-tap).

```sh
brew install --cask wlkr-si/tap/knell
```

Choose **Knell → Check for Updates…**, right-click the menu bar bell, or click the version number. Knell checks GitHub for a newer stable release. You choose when to install it.

- **Direct download** — Choose **View release**, download the update, quit Knell and replace your copy in Applications.
- **Homebrew** — Quit Knell and run `brew upgrade --cask wlkr-si/tap/knell`.

## Try it

1. Set **10 clicks / sec** and choose **10 clicks** under Repeat.
2. Click **Test**. Knell counts mouse-down and mouse-up pairs inside the app and shows the measured rate. A test runs for up to three seconds and never clicks on your desktop.
3. Choose **Open System Settings**. Under Privacy and Security, turn on **Knell** in **Device Control and Data Access** or **Accessibility**, depending on your macOS version. Authenticate if asked. If Knell still shows **Setup**, quit it with **Command + Q** and reopen it. Look for **Ready**.
4. Point at the target and use the shortcut, or click **Start in 3s** and move the pointer into position. Clicks follow the pointer.

**To stop**, use the shortcut again or move to the menu bar. Escape also stops a run when available. Closing Knell’s window stops the current run. Use the bell in the menu bar to reopen it, or quit with Command + Q.

## Controls

- Drag the ruler or type a whole number. Choose 1–10,000 clicks per second or 1–60,000 milliseconds between clicks. Switching units rounds to a supported whole number.
- Choose the left, middle, or right button. Repeat until stopped or set a count of up to 9,999,999 clicks.
- Choose a different global shortcut if the default is in use. On some keyboards, function keys require Fn.

The rate is a target. **Test** measures pairs inside Knell. A live run counts pairs sent to macOS. The receiving app can run more slowly and may keep processing clicks after you stop. Start with a small repeat count when trying a higher speed.

Run `./project bench` to measure local throughput and CPU time per pair without clicking the desktop. See [performance measurements](docs/performance.md) for the difference between a local test and clicks received by another Mac app.

## Privacy and development

macOS grants broad control with this permission. Knell uses it to post mouse clicks. Preferences stay on the Mac. Knell contacts the [GitHub Releases API](https://api.github.com/repos/wlkr-si/knell/releases/latest) only when you request an update check. The request sends no click history or settings. There is no telemetry, login item, or keyboard recording.

## Build on Mac

Development uses Apple silicon, Xcode 27.2 with Swift 6.4, and [rustup](https://rustup.rs/) with the pinned Rust toolchain. The app uses Apple frameworks and the Rust standard library.

```sh
git clone https://github.com/wlkr-si/knell.git
cd knell
./project install
open "$HOME/Applications/Knell.app"
```

This builds a local copy. If you have an Apple development certificate, use `CODE_SIGN_IDENTITY="Apple Development" ./project install` for a consistent signing identity across builds. macOS may ask you to renew permission after an ad hoc rebuild or a switch between local and public signing identities.

Run `./project check` for formatting, linting, property-list validation, and Swift type checking. Run `./project build` to produce `build/Knell.app` without installing it. See [Mac releases](docs/releasing.md) for versioning, local packages, signing and publication.

The [Rust engine](docs/engine.md) owns timing, cancellation, and repeat limits. The current desktop app is macOS only. Windows needs its own input adapter and interface.

[Report an issue](https://github.com/wlkr-si/knell/issues) · [MIT license](LICENSE)
