# Mac releases

Knell reads its marketing version from `Cargo.toml`. The builder writes it to `CFBundleShortVersionString` in the app. The panel, About window and update checker use the bundle value. Stable GitHub tags must match `vMAJOR.MINOR.PATCH`. The checker compares the three numbers in order and skips drafts and prereleases.

## Prepare the build

1. Set the new version in `Cargo.toml`, regenerate `Cargo.lock` with `cargo generate-lockfile --offline`, and increment `CFBundleVersion` in `macos/Info.plist`.
2. Write `docs/releases/<version>.md` with the platform, installation instructions, changes and any limitations. Refresh screenshots if the interface has changed.
3. On an Apple silicon Mac, run `./project version`, `./project check` and `./project bench`. Use **Test** in the app. Verify the update menu and the default shortcut while idle.
4. Use `./project package` to inspect a local build. It requires Python 3, Xcode and [uv](https://docs.astral.sh/uv/). The disk image builder runs through `uvx` at a pinned version. Keep the files under `build/local` on your Mac.

## Prepare signing once

A Developer ID Application identity signs both Knell and the disk image. Apple notarization uses a separate credential. These commands run on demand on a Mac with Xcode tools installed.

1. Reuse an existing local [Developer ID Application identity](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) if possible. The certificate and its matching private key must be available together. Keep an encrypted backup of the identity.
2. Run `./project signing-check` to find a valid identity and check any configured notarization credentials. To select one certificate, set `KNELL_SIGN_IDENTITY` to its 40-character fingerprint from `security find-identity -v -p codesigning`. Use `KNELL_SIGN_KEYCHAIN` for a specific keychain file and `KNELL_TEAM_ID` if you are signing a fork with your own team.
3. Run `./project signing-check --exercise` at the Mac. This signs a disposable executable twice in dry-run mode and saves neither signature. Check that the prompt names `codesign` and the intended private key. On a personal Mac, **Always Allow** lets any process invoking `codesign` use this key while the keychain is unlocked. The second attempt should complete without a prompt. [Apple explains the permission](https://developer.apple.com/forums/thread/712005).
4. For more isolation, use a [dedicated signing keychain](https://developer.apple.com/forums/thread/732320). Unlock it only for a trusted release and lock it on exit. Keep it available for both signing steps, including the wait for the first notarization. Never expose release keys to pull-request builds.
5. For notarization, supply `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID` for an App Store Connect team API key. Alternatively, create a Keychain profile with `xcrun notarytool store-credentials` and set `NOTARY_PROFILE` to its name. The profile takes precedence. Keep all secrets outside the checkout.

## Sign and notarize

Build from the commit you intend to tag. With a local signing identity and notarization credentials ready, run the following command.

```sh
./project release --direct
```

This signs the app with hardened runtime and a secure timestamp, then submits it to Apple and staples the ticket. The ZIP and disk image contain the same app. The disk image is signed and notarized separately. The command checks Gatekeeper, the mounted disk image, the extracted ZIP and the checksums before placing the files under `build/release/<version>/`. It needs `uvx` and does not require an interactive Xcode account. It never publishes files.

To add a disk image to a ZIP-only release, first verify the original release ZIP and `SHA256SUMS` against the public download. Place both in `build/release/<version>/` and run `./project release --dmg-only`. This checks the app and creates a DMG and its own `.dmg.sha256` file without rebuilding the app or replacing either published file. Upload only the two new files to the same release.

### Xcode cloud signing

`./project release` uses an Apple Development identity and Xcode automatic distribution signing. Set `CODE_SIGN_IDENTITY` if several development identities are installed. Set `SIGNED_APP` to the absolute path of an existing Developer ID export to skip the build and export. The default output is a notarized ZIP. To include a disk image with this path, set `DMG_SIGN_IDENTITY` to the local Developer ID Application certificate fingerprint. [Cloud signing cannot sign a separate disk image](https://developer.apple.com/forums/thread/799215).

Check rejected submissions with `xcrun notarytool log <submission-id> --keychain-profile knell`, substituting the profile name or team API key arguments you used.

## Publish

Push the reviewed commit to the public repository. Create a draft against that exact commit, with the verified downloads and checksums.

```sh
version=$(./project version)
tag="v$version"
dir="build/release/$version"
(cd "$dir" && shasum -a 256 -c SHA256SUMS)
git tag -a "$tag" -m "Knell $version"
git push origin "refs/tags/$tag"
gh release create "$tag" --draft --verify-tag --title "Knell $version" \
  --notes-file "docs/releases/$version.md" \
  "$dir"/Knell-"$version"-macos-arm64.* "$dir/SHA256SUMS"
```

Review the draft and compare its asset digests with the local checksums. Publish with `gh release edit "$tag" --draft=false --latest`. Download the public assets to a fresh directory, verify the checksums again and check the app with `xcrun stapler validate` and `spctl --assess --type execute --verbose=2`.

## Homebrew and the website

Keep the versioned ZIP in every stable release, including releases with a DMG. In a clean checkout of [the WLKR.SI tap](https://github.com/wlkr-si/homebrew-tap), run `./scripts/update-knell.sh` on a Mac. It verifies the public download and updates the cask version and SHA-256. Review `git diff -- Casks/knell.rb`, commit and push the change. Run `brew update`, then check `brew livecheck --cask wlkr-si/tap/knell` and `brew audit --strict --online --cask wlkr-si/tap/knell`. Confirm a fresh `brew install --cask wlkr-si/tap/knell` in a clean environment or upgrade a Homebrew installation with `brew upgrade --cask wlkr-si/tap/knell`.

Use the signed DMG for the website download. Verify the downloaded disk image with `codesign --verify --strict`, `xcrun stapler validate` and `spctl --assess --type open --context context:primary-signature --verbose=2` before announcing it. Update the version, release date and download URL together in the studio website’s Knell product record. Verify the live download and copy the Homebrew command from the page. Use **Check for Updates…** on the installed release and an earlier build. Leave published downloads intact. Ship fixes under a new version.
