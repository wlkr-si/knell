import datetime
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


HELPER = "Contents/Helpers/knell-update"


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def read(*args):
    return subprocess.check_output(args, text=True).strip()


def info(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())


def signature(app):
    result = run("codesign", "-dvvv", app, text=True, stderr=subprocess.PIPE)
    return result.stderr.splitlines()


def field(lines, key):
    return next((line.split("=", 1)[1] for line in lines if line.startswith(key + "=")), "")


def developer_id():
    team = os.environ.get("KNELL_TEAM_ID", "QP9SJRTA44")
    pinned = os.environ.get("KNELL_SIGN_IDENTITY", "").upper()
    if not re.fullmatch(r"[A-Z0-9]{10}", team) or (pinned and not re.fullmatch(r"[0-9A-F]{40}", pinned)):
        sys.exit("Expected a ten-character team ID and a 40-character hexadecimal certificate fingerprint.")
    keychain = os.environ.get("KNELL_SIGN_KEYCHAIN")
    paths = [Path(keychain).expanduser().resolve()] if keychain else []
    if paths and not paths[0].is_file():
        sys.exit("KNELL_SIGN_KEYCHAIN must name an existing keychain file.")
    identities = read("/usr/bin/security", "find-identity", "-v", "-p", "codesigning", *paths)
    matches = re.findall(r'\b([A-F0-9]{40}) "Developer ID Application: [^"]+ \(' + team + r'\)"', identities)
    choices = [value for value in matches if not pinned or value == pinned]
    if len(set(choices)) == 1 and len(choices) > 1:
        sys.exit("The same certificate appears in multiple keychains. Select one with KNELL_SIGN_KEYCHAIN.")
    if len(choices) != 1:
        sys.exit(f"Found {len(choices)} matching Developer ID Application identities for {team}. "
                 "Unlock the signing keychain and select one with KNELL_SIGN_IDENTITY.")
    print(f"Developer ID Application · team {team} · certificate ending {choices[0][-8:]}", flush=True)
    return choices[0], team, paths


def sign(target, identity, *options, timeout=90):
    fingerprint, _, paths = identity
    selection = ["--keychain", *paths] if paths else []
    try:
        run("/usr/bin/codesign", *selection, "--sign", fingerprint, *options, target,
            timeout=timeout, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        sys.exit("Signing timed out. Check keychain access with ./project signing-check --exercise on the Mac.")


def signing_check(exercise):
    identity = developer_id()
    if exercise:
        with tempfile.TemporaryDirectory() as folder:
            sample = Path(folder) / "Knell-signing-check"
            shutil.copyfile("/usr/bin/true", sample)
            for attempt in (1, 2):
                print(f"Signing dry run {attempt} of 2", flush=True)
                sign(sample, identity, "--force", "--dryrun", "--timestamp=none", timeout=180)
        print("Both signing dry runs succeeded. No signature was saved.")
    else:
        print("Key access untested. Use --exercise at the Mac to try two signing dry runs.")
    if os.environ.get("NOTARY_PROFILE") or os.environ.get("ASC_KEY_PATH"):
        run("xcrun", "notarytool", "history", *credentials(), "--output-format", "json",
            stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL, timeout=60)
        print("Apple accepted the notarization credentials.")
    else:
        print("No notarization credentials supplied. Only signing was checked.")


def export(app, work):
    lines = signature(app)
    team = field(lines, "TeamIdentifier")
    identity = field(lines, "Authority")
    if not team or not identity.startswith("Apple Development: "):
        sys.exit("Build the archive with an Apple Development identity.")
    archive = work / "Knell.xcarchive"
    destination = work / "export"
    options = work / "ExportOptions.plist"
    run("ditto", app, archive / "Products/Applications/Knell.app")
    metadata = info(app)
    properties = {
        "ApplicationPath": "Applications/Knell.app",
        "Architectures": ["arm64"],
        "SigningIdentity": identity,
        "Team": team,
        "IconPaths": ["Applications/Knell.app/Contents/Resources/Knell.icns"],
    }
    for key in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString"):
        properties[key] = metadata[key]
    (archive / "Info.plist").write_bytes(plistlib.dumps({
        "ArchiveVersion": 2,
        "CreationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
        "Name": "Knell",
        "SchemeName": "Knell",
        "ApplicationProperties": properties,
    }))
    options.write_bytes(plistlib.dumps({
        "method": "developer-id",
        "signingStyle": "automatic",
        "teamID": team,
        "destination": "export",
    }))
    run("xcodebuild", "-exportArchive", "-archivePath", archive, "-exportPath", destination,
        "-exportOptionsPlist", options, "-allowProvisioningUpdates")
    return destination / "Knell.app"


def credentials():
    if os.environ.get("NOTARY_PROFILE"):
        return ["--keychain-profile", os.environ["NOTARY_PROFILE"]]
    if all(os.environ.get(k) for k in ("ASC_KEY_PATH", "ASC_ISSUER_ID", "ASC_KEY_ID")):
        return ["--key", os.environ["ASC_KEY_PATH"], "--issuer", os.environ["ASC_ISSUER_ID"],
                "--key-id", os.environ["ASC_KEY_ID"]]
    sys.exit("Set NOTARY_PROFILE or provide App Store Connect API key credentials.")


def notarize(artifact, target):
    print(f"Submitting {artifact.name} to Apple", flush=True)
    options = [*credentials(), "--output-format", "json"]
    submission = json.loads(read("xcrun", "notarytool", "submit", artifact, *options))
    print("Waiting for Apple", submission["id"], flush=True)
    receipt = json.loads(read("xcrun", "notarytool", "wait", submission["id"], *options))
    if receipt["id"] != submission["id"]:
        sys.exit("The notarization receipt did not match this submission.")
    print(receipt["id"], receipt["status"], flush=True)
    if receipt["status"] != "Accepted":
        sys.exit("Apple did not accept the submission. Inspect it with xcrun notarytool log.")
    run("xcrun", "stapler", "staple", target)
    run("xcrun", "stapler", "validate", target)


def validate(app, version, release):
    run("codesign", "--verify", "--strict", "--deep", app)
    metadata = info(app)
    expected = plistlib.loads(Path("macos/Info.plist").read_bytes())
    expected["CFBundleShortVersionString"] = version
    if metadata != expected or app.name != "Knell.app":
        sys.exit("The app does not match the current release metadata.")
    for binary in ("Contents/MacOS/Knell", HELPER):
        if read("lipo", "-archs", app / binary) != "arm64":
            sys.exit("This release targets Apple silicon.")
    if release:
        for target in (app, app / HELPER):
            lines = signature(target)
            if not (field(lines, "Authority").startswith("Developer ID Application: ")
                    and "runtime" in field(lines, "CodeDirectory v")
                    and field(lines, "Timestamp")):
                sys.exit("A timestamped Developer ID signature with hardened runtime is required.")


def zip_app(app, output):
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, output)


def verify_copy(app, folder, version, release):
    copy = folder / "Knell.app"
    validate(copy, version, release)
    for binary in ("Contents/MacOS/Knell", HELPER):
        run("cmp", app / binary, copy / binary)
    if release:
        run("xcrun", "stapler", "validate", copy)
        run("spctl", "--assess", "--type", "execute", "--verbose=2", copy)


def disk_image(work, app, image, version, release, identity=None):
    run("build/disk-image", work)
    tool_env = {name: os.environ[name] for name in ("HOME", "PATH", "TMPDIR", "LANG") if name in os.environ}
    run("uvx", "--from", "dmgbuild==2.0.0", "dmgbuild", "-s", "scripts/dmg.py",
        f"-Dapp={app}", f"-Dbackground={work / 'Install.png'}", "Knell", image, env=tool_env)
    if release:
        team = field(signature(app), "TeamIdentifier")
        if identity and identity[1] != team:
            sys.exit("The app and disk image must use the same developer team.")
        signer = identity or (os.environ["DMG_SIGN_IDENTITY"], team, [])
        sign(image, signer, "--timestamp", "--identifier", "si.wlkr.knell.dmg")
        run("codesign", "--verify", "--strict", image)
        lines = signature(image)
        if not (field(lines, "TeamIdentifier") == team and field(lines, "Timestamp")
                and field(lines, "Authority").startswith("Developer ID Application: ")
                and field(lines, "Identifier") == "si.wlkr.knell.dmg"):
            sys.exit("Expected a timestamped Developer ID disk image from the app's team.")
        notarize(image, image)
        run("spctl", "--assess", "--type", "open", "--context", "context:primary-signature",
            "--verbose=2", image)
    run("hdiutil", "verify", "-quiet", image)
    mount = work / "volume"
    run("hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount, image)
    try:
        if os.readlink(mount / "Applications") != "/Applications":
            sys.exit("The installer has the wrong Applications link.")
        verify_copy(app, mount, version, release)
    finally:
        run("hdiutil", "detach", "-quiet", mount)


def add_disk_image(work, version, destination):
    stem = f"Knell-{version}-macos-arm64"
    archive = destination / f"{stem}.zip"
    image = work / f"{stem}.dmg"
    checksum = image.with_suffix(".dmg.sha256")
    if any((destination / item.name).exists() for item in (image, checksum)):
        sys.exit("The disk image or checksum already exists. No files changed.")
    if not archive.is_file() or not (destination / "SHA256SUMS").is_file():
        sys.exit(f"Place the released ZIP and SHA256SUMS in {destination} first.")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if f"{digest}  {archive.name}" not in (destination / "SHA256SUMS").read_text().splitlines():
        sys.exit("The release ZIP does not match its checksum.")
    run("ditto", "-x", "-k", archive, work / "unpacked")
    app = work / "unpacked/Knell.app"
    validate(app, version, True)
    run("xcrun", "stapler", "validate", app)
    run("spctl", "--assess", "--type", "execute", "--verbose=2", app)
    credentials()
    disk_image(work, app, image, version, True, developer_id())
    with checksum.open("x") as output:
        run("shasum", "-a", "256", image.name, cwd=work, stdout=output)
    run("shasum", "-a", "256", "-c", checksum.name, cwd=work)
    published_image = destination / image.name
    os.link(image, published_image)
    try:
        os.link(checksum, destination / checksum.name)
    except BaseException:
        if published_image.exists() and published_image.samefile(image):
            published_image.unlink()
        raise
    print(f"Added {image.name} and its checksum. Preserved the ZIP and SHA256SUMS.")


def package(work, release, version, destination, direct=False):
    app = Path("build/Knell.app").resolve()
    identity = None
    if release:
        credentials()
        if direct:
            identity = developer_id()
            validate(app, version, False)
            run("ditto", app, work / "Knell.app")
            app = work / "Knell.app"
            options = ["--force", "--timestamp", "--options", "runtime"]
            sign(app / HELPER, identity, *options, "--identifier", "si.wlkr.knell.update")
            sign(app, identity, *options)
        elif os.environ.get("SIGNED_APP"):
            app = work / "Knell.app"
            run("ditto", os.environ["SIGNED_APP"], app)
        else:
            app = export(app, work)
    validate(app, version, release)
    if identity and field(signature(app), "TeamIdentifier") != identity[1]:
        sys.exit("Unexpected developer team on the signed app.")
    if release:
        if subprocess.call(["xcrun", "stapler", "validate", app], stdout=subprocess.DEVNULL):
            upload = work / f"Knell-{version}.zip"
            zip_app(app, upload)
            notarize(upload, app)
        run("spctl", "--assess", "--type", "execute", "--verbose=2", app)
        run("syspolicy_check", "distribution", app)
    output = work / "artifacts"
    output.mkdir()
    stem = f"Knell-{version}-macos-arm64" + ("" if release else "-local")
    archive = output / f"{stem}.zip"
    zip_app(app, archive)
    unpacked = work / "unpacked"
    run("ditto", "-x", "-k", archive, unpacked)
    verify_copy(app, unpacked, version, release)
    files = [archive.name]
    if not release or direct or os.environ.get("DMG_SIGN_IDENTITY"):
        image = output / f"{stem}.dmg"
        disk_image(work, app, image, version, release, identity)
        files.append(image.name)
    with (output / "SHA256SUMS").open("w") as sums:
        run("shasum", "-a", "256", *files, stdout=sums, cwd=output)
    run("shasum", "-a", "256", "-c", "SHA256SUMS", cwd=output)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if release:
        output.rename(destination)
    else:
        destination.mkdir(exist_ok=True)
        for item in output.iterdir():
            item.replace(destination / item.name)
    print(f"Verified {destination}")


if __name__ == "__main__":
    if sys.argv[1:] == ["preflight"]:
        credentials()
        developer_id()
        sys.exit(0)
    if sys.argv[1:] in (["signing-check"], ["signing-check", "--exercise"]):
        signing_check("--exercise" in sys.argv)
        sys.exit(0)
    if len(sys.argv) != 3 or sys.argv[1] not in ("package", "release", "direct", "dmg-only"):
        sys.exit("Use ./project signing-check [--exercise], package or release [--direct|--dmg-only].")
    mode = sys.argv[1]
    release = mode != "package"
    version = sys.argv[2]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        sys.exit("Knell releases use a three-part numeric version.")
    destination = Path("build") / ("release" if release else "local") / version
    if release and mode != "dmg-only" and destination.exists():
        sys.exit(f"{destination} already exists. Move it aside before repackaging.")
    with tempfile.TemporaryDirectory(dir="build", prefix="package-") as folder:
        work = Path(folder).resolve()
        if mode == "dmg-only":
            add_disk_image(work, version, destination)
        else:
            package(work, release, version, destination, mode == "direct")
