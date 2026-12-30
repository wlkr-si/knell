# Knell releases

Knell reads its marketing version from `Cargo.toml`. The builder writes it to `CFBundleShortVersionString` in the app. The panel, About window and updater use the bundle value. Stable GitHub tags must match `vMAJOR.MINOR.PATCH`. The Mac app reads the [WLKR.SI feed](https://wlkr.si/release/knell/desktop/stable.json). The Windows app reads GitHub and skips drafts and prereleases.

## Prepare the build

1. Set the new version in `Cargo.toml`, regenerate `Cargo.lock` with `cargo generate-lockfile --offline`, and increment `CFBundleVersion` in `macos/Info.plist`.
2. Write `docs/releases/<version>.md` with the platform, installation instructions, changes and any limitations. Refresh screenshots if the interface has changed.
3. On an Apple silicon Mac, run `./project version`, `./project check` and `./project bench`. Use **Test** in the app. Rehearse an update and a restart with a [disposable copy](../updater/README.md#rehearse-safely). Verify the update menu and the default shortcut while idle.
4. Use `./project package` to inspect a local build. It requires Python 3, Xcode, [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26) and [uv](https://docs.astral.sh/uv/). The disk image builder runs through `uvx` at a pinned version. Keep the files under `build/local` on your Mac.

## Prepare Mac signing once

A Developer ID Application identity signs both Knell and the disk image. Apple notarization uses a separate credential. These commands run on demand on a Mac with Xcode tools installed.

1. Reuse an existing local [Developer ID Application identity](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) if possible. The certificate and its matching private key must be available together. Keep an encrypted backup of the identity.
2. Run `./project signing-check` to find a valid identity and check any configured notarization credentials. To select one certificate, set `KNELL_SIGN_IDENTITY` to its 40-character fingerprint from `security find-identity -v -p codesigning`. Use `KNELL_SIGN_KEYCHAIN` for a specific keychain file and `KNELL_TEAM_ID` if you are signing a fork with your own team.
3. Run `./project signing-check --exercise` at the Mac. This signs a disposable executable twice in dry-run mode and saves neither signature. Check that the prompt names `codesign` and the intended private key. On a personal Mac, **Always Allow** lets any process invoking `codesign` use this key while the keychain is unlocked. The second attempt should complete without a prompt. [Apple explains the permission](https://developer.apple.com/forums/thread/712005).
4. For more isolation, use a [dedicated signing keychain](https://developer.apple.com/forums/thread/732320). Unlock it only for a trusted release and lock it on exit. Keep it available for both signing steps, including the wait for the first notarization. Never expose release keys to pull-request builds.
5. For notarization, supply `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID` for an App Store Connect team API key. Alternatively, create a Keychain profile with `xcrun notarytool store-credentials` and set `NOTARY_PROFILE` to its name. The profile takes precedence. Keep all secrets outside the checkout.

## Sign and notarize a Mac build

Build from the commit you intend to tag. With a local signing identity and notarization credentials ready, run the following command.

```sh
./project release --direct
```

This signs the app with hardened runtime and a secure timestamp, then submits it to Apple and staples the ticket. The ZIP and disk image contain the same app. The disk image is signed and notarized separately. The command checks Gatekeeper, the mounted disk image, the extracted ZIP and the checksums before placing the files under `build/release/<version>/`. It needs `uvx` and does not require an interactive Xcode account. It never publishes files.

To add a disk image to a ZIP-only release, first verify the original release ZIP and `SHA256SUMS` against the public download. Place both in `build/release/<version>/` and run `./project release --dmg-only`. This checks the app and creates a DMG and its own `.dmg.sha256` file without rebuilding the app or replacing either published file. Upload only the two new files to the same release.

### Xcode cloud signing

`./project release` uses an Apple Development identity and Xcode automatic distribution signing. Set `CODE_SIGN_IDENTITY` if several development identities are installed. Set `SIGNED_APP` to the absolute path of an existing Developer ID export to skip the build and export. The default output is a notarized ZIP. To include a disk image with this path, set `DMG_SIGN_IDENTITY` to the local Developer ID Application certificate fingerprint. [Cloud signing cannot sign a separate disk image](https://developer.apple.com/forums/thread/799215).

Check rejected submissions with `xcrun notarytool log <submission-id> --keychain-profile knell`, substituting the profile name or team API key arguments you used.

## Release from a tag

The [Release workflow](../.github/workflows/release.yml) publishes a complete GitHub release from one commit. A local pre-push hook on the designated Apple silicon Mac builds the signed downloads. GitHub builds both Windows installers, checks all four files, generates `SHA256SUMS` and publishes the draft. No Apple signing keys go to GitHub. Branch pushes, the Windows package workflow alone and forks cannot publish an official release.

### Configure the signing checkout once

Use this only in the official maintainer checkout. The Mac must have GitHub CLI access to the repository, Python 3.11 or newer and a trusted local executable at `~/.config/knell/release`. Its `build` command provisions the Developer ID identity and notarization credential for `./project release --direct`, then removes the temporary keychain. Keep keys, passwords and private machine configuration outside Git. Run `python3 scripts/release/install-hook.py` once. The installer copies the hook to the local Git directory and forwards existing hooks, including Git LFS. It leaves global Git configuration alone.

### Ship

Commit the checked version, build number, release notes and source. Push main before pushing a single new version tag from the clean signing checkout.

```sh
git push origin main
version=$(./project version)
git tag -a "v$version" -m "Knell $version"
git push origin "refs/tags/v$version"
```

Keep the Mac awake and the checkout unchanged until the push finishes. The hook validates the version and remote main commit before signing. It stages only the ZIP and DMG in a draft pinned to that commit and verifies GitHub’s SHA-256 digests. If GitHub takes a moment to show a new draft or download, the hook retries the read for up to 15 seconds. The tag push then starts [GitHub Actions](https://github.com/wlkr-si/knell/actions/workflows/release.yml). The Windows builds run on separate native x64 and ARM64 hosts with read access. Each installs the app, runs the in-app **Test**, captures the panel and removes its copy. The publishing job checks the Windows digests, Mac team, signatures, tickets and version. Only this job can write to the release.

Before shipping a change to Windows packaging, run **Actions → Windows packages → Run workflow** on main. This builds both installers and captures the panel without publishing. For a Windows source build use `./scripts/build-windows.ps1 -Package` from PowerShell 7 with the native MSVC tools, Windows SDK and rustup. The script verifies the pinned Inno Setup compiler download. Windows releases currently lack Authenticode signatures.

### Recovery

- If the push is interrupted, inspect the draft. Retry the same push from the same clean commit. A matching local build and matching draft files are reused. Move an incomplete local build aside for inspection before rebuilding. A different draft or checksum stops the push.
- A tag created in another checkout cannot sign on this Mac. If the tag already exists and the draft is missing, check out the exact clean tagged main tip on the signing Mac and prepare the draft with the installed hook as described below. Re-run the release for the same tag. Never move a published tag.
- If a runner fails after the tag reaches GitHub, fix transient failures with **Re-run failed jobs**. This reuses the successful jobs’ artifacts. Rebuilding Windows can change installer digests. Inspect any stale draft assets before attempting a fresh run. A source fix needs a new version and tag.
- To disable the local hook, restore the previous repository-local `core.hooksPath` setting. If the checkout used the global default, run `git config --local --unset core.hooksPath`. Keep the private signing setup separate.

To prepare a missing draft, use the same validation and signing path on the configured Mac. Replace the version in this example with the actual existing tag.

```sh
python3 scripts/release/pre-push.py --stage v1.1.0
```

After publication, download the four files and `SHA256SUMS` from the public release in a fresh directory and run `shasum -a 256 -c SHA256SUMS`. Check the extracted Mac app with `xcrun stapler validate` and `spctl --assess --type execute --verbose=2`. The cask and studio website have their own release procedures.

## Update feed

The Release workflow starts [Publish release](../.github/workflows/publish-release.yml) as its last step. Signatures and tickets were already verified on a Mac in that workflow. This job checks the published files against `SHA256SUMS`, then puts the version on the feed through GitHub’s short-lived identity token. No release secret is stored. Direct installs can then update. Homebrew copies wait until the cask has the same version and hash.

After pushing the cask, run the job again to tell Homebrew copies.

```sh
gh workflow run publish-release.yml --repo wlkr-si/knell --ref main -f tag="v$version"
```

Repeating it for the same release changes nothing. If the job is unavailable, publish from the studio’s release checkout. Add `--dry-run` to preview.

```sh
./wlkr-release publish knell --tag "v$version" --json
./wlkr-release verify knell --json
```

An update must open and report back within 30 seconds or Knell restores the previous version. Keep the `--updated` launch argument working in every release.

## Homebrew and the website

Keep the versioned ZIP in every stable release, including releases with a DMG. In a clean checkout of [the WLKR.SI tap](https://github.com/wlkr-si/homebrew-tap), run `./scripts/update-knell.sh` on a Mac. It verifies the public download and updates the cask version and SHA-256. Review `git diff -- Casks/knell.rb`, commit and push the change. Run `brew update`, then check `brew livecheck --cask wlkr-si/tap/knell` and `brew audit --strict --online --cask wlkr-si/tap/knell`. Confirm a fresh `brew install --cask wlkr-si/tap/knell` in a clean environment or upgrade a Homebrew installation with `brew upgrade --cask wlkr-si/tap/knell`.

Use the signed DMG for the website download. Verify the downloaded disk image with `codesign --verify --strict`, `xcrun stapler validate` and `spctl --assess --type open --context context:primary-signature --verbose=2` before announcing it. Update the version, release date and download URL together in the studio website’s Knell product record. Refresh the two Windows hashes in the website from the public installers. Verify each live download and the Homebrew and PowerShell commands. Use **Check for Updates…** on the installed release and an earlier build. Leave published downloads intact. Ship fixes under a new version.
