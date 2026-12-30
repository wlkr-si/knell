# Knell

A small, native auto clicker for Mac and Windows. Point at a target and press **Control + Shift + Space** to start. Press it again to stop.

[Download Knell](https://wlkr.si/knell) · [Releases](https://github.com/wlkr-si/knell/releases) · [Build on Mac](#build-on-mac) · [Build on Windows](#build-on-windows)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/knell-dark.png">
  <img src="docs/knell-light.png" alt="Knell after a local test of ten left clicks at ten clicks per second" width="408">
</picture>
<img src="docs/knell-windows.png" alt="Knell for Windows measuring ten clicks per second inside the app" width="408">

## Install and update

### Mac

Knell runs on Apple silicon Macs with macOS 15 or later. Both installation methods use the same app, signed with Developer ID and notarized by Apple.

**[Download for Mac](https://wlkr.si/knell)**, open the disk image and drag **Knell** into **Applications**. You can also install from the [WLKR.SI Homebrew tap](https://github.com/wlkr-si/homebrew-tap).

```sh
brew install --cask wlkr-si/tap/knell
```

Choose **Knell → Check for Updates…**, right-click the menu bar bell, or click the version number. Knell checks [wlkr.si](https://wlkr.si/release/knell/desktop/stable.json) for a newer version only when you ask.

- **Direct download** — Choose **Update**, then **Restart** when it is ready. Knell finishes or stops clicking before it can restart. If the new version doesn’t open, your previous copy comes back. Version 1.1.1 and earlier can’t do this. Install 1.2.0 over them once.
- **Homebrew** — Knell shows the command. Quit Knell and run `brew upgrade --cask wlkr-si/tap/knell`.

### Windows

[Choose x64 or ARM64](https://wlkr.si/knell?platform=windows) on Windows 10 version 1809 or later, or Windows 11. Check **Settings → System → About → System type**. Intel and AMD PCs use x64. Arm PCs use ARM64.

Open the installer or copy the PowerShell command beside it. The command checks the SHA-256 hash before launching the same installer. Knell installs under your user account and adds a Start menu shortcut. **The Windows downloads are unsigned.** Windows may display an unknown publisher warning or block installation. Keep your security settings enabled. You can also [build the app yourself](#build-on-windows).

Click the version number to check for an update. To upgrade, right-click the tray bell, choose **Quit Knell** and run the new installer. To uninstall, remove Knell from Installed apps. Your preferences stay in your user profile.

## Try it

1. Set **10 clicks / sec** and choose **10 clicks** under Repeat.
2. Click **Test**. Knell counts mouse-down and mouse-up pairs inside the app and shows the measured rate. A test runs for up to three seconds and never clicks on your desktop.
3. On Windows, use a regular, non-elevated target window. On Mac, choose **Open System Settings**. Under Privacy and Security, turn on **Knell** in **Device Control and Data Access** or **Accessibility**, depending on your macOS version. Authenticate if asked. If Knell still shows **Setup**, quit it with **Command + Q** and reopen it. Look for **Ready**.
4. Point at the target and use the shortcut, or click **Start in 3s** and move the pointer into position. Clicks follow the pointer.

**To stop**, press the shortcut again or move over Knell, the Windows taskbar or the Mac menu bar. Escape also stops a run when available. Closing Knell’s window ends the run. Reopen it with the bell in the system tray or menu bar.

## Controls

- Drag the ruler or type a whole number. Choose 1–10,000 clicks per second or 1–60,000 milliseconds between clicks. Switching units rounds to a supported whole number.
- Choose the left, middle, or right button. Repeat until stopped or set a count of up to 9,999,999 clicks.
- Choose a different global shortcut if the default is in use. On some keyboards, function keys require Fn.

The rate is a target. **Test** measures pairs inside Knell. A live run counts pairs sent to the operating system. The receiving app can run more slowly and may keep processing clicks after you stop. Start with a small repeat count when trying a higher speed.

Run `./project bench` to measure local throughput and CPU time per pair without clicking the desktop. See [performance measurements](docs/performance.md) for the difference between a local test and clicks received by another Mac app.

## Privacy and development

The Mac permission grants broad control over other apps. Knell uses it to post mouse clicks. Windows uses the system SendInput API with your existing user permissions. Preferences stay on your computer. Knell uses the network only when you check for or install an update. The Mac app contacts wlkr.si and sends its version. The Windows app contacts [GitHub Releases](https://github.com/wlkr-si/knell/releases/latest). Neither request includes click history or settings. There is no telemetry, login item, or keyboard recording.

## Build on Mac

Development uses Apple silicon, Xcode 27.2 with Swift 6.4, [rustup](https://rustup.rs/) with the pinned Rust toolchain and [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). The app uses Apple frameworks and the Rust standard library. Blood builds the [updater](updater/README.md).

```sh
git clone https://github.com/wlkr-si/knell.git
cd knell
./project install
open "$HOME/Applications/Knell.app"
```

This builds a local copy. If you have an Apple development certificate, use `CODE_SIGN_IDENTITY="Apple Development" ./project install` for a consistent signing identity across builds. macOS may ask you to renew permission after an ad hoc rebuild or a switch between local and public signing identities.

The Mac app has commands for status, tests, pictures and updates. Run `Knell.app/Contents/MacOS/Knell help`.

Run `./project check` for formatting, linting, property-list validation, and Swift type checking. Run `./project build` to produce `build/Knell.app` without installing it. See [Releases](docs/releasing.md) for versioning, signing and publication from a tag.

## Build on Windows

Install [rustup](https://rustup.rs/), PowerShell 7 and Visual Studio with **Desktop development with C++**, the Windows SDK and the MSVC tools for your architecture. From the repository root, run the following in PowerShell.

```powershell
./scripts/build-windows.ps1
```

Open `Knell.exe` under `build/windows/x64` or `build/windows/arm64`. Add `-Package` to build a per-user installer with Inno Setup. The version and hash of the installer compiler are pinned in the build script.

The [Rust engine](docs/engine.md) owns timing, cancellation and repeat limits. Swift and AppKit host the Mac app. Windows uses a native Win32 panel, tray icon and input adapter.

[Report an issue](https://github.com/wlkr-si/knell/issues) · [MIT license](LICENSE)
