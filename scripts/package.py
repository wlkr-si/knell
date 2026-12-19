import datetime
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path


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
    if read("lipo", "-archs", app / "Contents/MacOS/Knell") != "arm64":
        sys.exit("This release targets Apple silicon.")
    if release:
        lines = signature(app)
        if not (field(lines, "Authority").startswith("Developer ID Application: ")
                and "runtime" in field(lines, "CodeDirectory v")
                and field(lines, "Timestamp")):
            sys.exit("A timestamped Developer ID signature with hardened runtime is required.")


def zip_app(app, output):
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, output)


def verify_copy(app, folder, version, release):
    copy = folder / "Knell.app"
    validate(copy, version, release)
    run("cmp", app / "Contents/MacOS/Knell", copy / "Contents/MacOS/Knell")
    if release:
        run("xcrun", "stapler", "validate", copy)
        run("spctl", "--assess", "--type", "execute", "--verbose=2", copy)


def disk_image(work, app, image, version, release):
    run("build/disk-image", work)
    tool_env = {name: os.environ[name] for name in ("HOME", "PATH", "TMPDIR", "LANG") if name in os.environ}
    run("uvx", "--from", "dmgbuild==2.0.0", "dmgbuild", "-s", "scripts/dmg.py",
        f"-Dapp={app}", f"-Dbackground={work / 'Install.png'}", "Knell", image, env=tool_env)
    if release:
        run("codesign", "--sign", os.environ["DMG_SIGN_IDENTITY"], "--timestamp", image)
        run("codesign", "--verify", "--strict", image)
        if field(signature(image), "TeamIdentifier") != field(signature(app), "TeamIdentifier"):
            sys.exit("The disk image must be signed by the app's team.")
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


def package(work, release, version, destination):
    app = Path("build/Knell.app").resolve()
    if release:
        credentials()
        if os.environ.get("SIGNED_APP"):
            app = work / "Knell.app"
            run("ditto", os.environ["SIGNED_APP"], app)
        else:
            app = export(app, work)
    validate(app, version, release)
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
    if not release or os.environ.get("DMG_SIGN_IDENTITY"):
        image = output / f"{stem}.dmg"
        disk_image(work, app, image, version, release)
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
    if len(sys.argv) != 3 or sys.argv[1] not in ("package", "release"):
        sys.exit("Use ./project package or ./project release.")
    release = sys.argv[1] == "release"
    version = sys.argv[2]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        sys.exit("Knell releases use a three-part numeric version.")
    destination = Path("build") / ("release" if release else "local") / version
    if release and destination.exists():
        sys.exit(f"{destination} already exists. Move it aside before repackaging.")
    with tempfile.TemporaryDirectory(dir="build", prefix="package-") as folder:
        package(Path(folder).resolve(), release, version, destination)
