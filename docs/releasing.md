# Mac releases

Knell reads its marketing version from `Cargo.toml`. The builder writes it to `CFBundleShortVersionString` in the app. The panel, About window and update checker use the bundle value. Stable GitHub tags must match `vMAJOR.MINOR.PATCH`. The checker compares the three numbers in order and skips drafts and prereleases.

## Prepare the build

1. Set the new version in `Cargo.toml`, regenerate `Cargo.lock` with `cargo generate-lockfile --offline`, and increment `CFBundleVersion` in `macos/Info.plist`.
2. Write `docs/releases/<version>.md` with the platform, installation instructions, changes and any limitations. Refresh screenshots if the interface has changed.
3. On an Apple silicon Mac, run `./project version`, `./project check` and `./project bench`. Use **Test** in the app. Verify the update menu and the default shortcut while idle.
4. Use `./project package` to inspect a local build. It requires Python 3, Xcode and [uv](https://docs.astral.sh/uv/). The disk image builder runs through `uvx` at a pinned version. Keep the files under `build/local` on your Mac.

## Sign and notarize

Build from the commit you intend to tag. Use an Apple Development identity for the right team and sign in to Xcode with Developer ID access. Set `NOTARY_PROFILE` to a Keychain profile created with `xcrun notarytool store-credentials`. Alternatively, supply `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID` for a team API key. Keep private keys outside the checkout.

```sh
NOTARY_PROFILE=knell ./project release
```

Xcode exports a Developer ID application with automatic signing. This can use cloud-managed signing. If multiple development identities are installed, set `CODE_SIGN_IDENTITY` to the full development identity. If you already have a Developer ID export of this build, set `SIGNED_APP` to its absolute path.

The command validates the version, architecture, hardened runtime and signature. It waits for Apple, staples the accepted app, builds a ZIP and extracts it. It checks the ticket, Gatekeeper assessment and executable before writing the archive and checksums to `build/release/<version>/`. A failed submission can be inspected with `xcrun notarytool log <submission-id> --keychain-profile knell`.

The default ZIP works with cloud-managed Developer ID signing. For an additional drag-to-install disk image, the team’s Account Holder can [create a Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) on the signing Mac. The matching private key must be in Keychain. Find the local identity with `security find-identity -v -p codesigning` and set `DMG_SIGN_IDENTITY` to its fingerprint. This also requires `uvx`. The command signs the disk image separately, submits it to Apple and verifies both the outer signature and the mounted app.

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

Update the version, release date and download URL together in the studio website’s Knell product record. Verify the live download and copy the Homebrew command from the page. Use **Check for Updates…** on the installed release and an earlier build. Leave published downloads intact. Ship fixes under a new version.
