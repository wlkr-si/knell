import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

REPO = "wlkr-si/knell"
API = f"repos/{REPO}/releases"
TAG = os.environ["GITHUB_REF_NAME"]
COMMIT = os.environ["GITHUB_SHA"]
VERSION = TAG[1:]
OUT = Path("downloads")
MAC = [f"Knell-{VERSION}-macos-arm64.{ext}" for ext in ("zip", "dmg")]
WINDOWS = [f"Knell-setup-{VERSION}-windows-{arch}.exe" for arch in ("x64", "arm64")]
FILES = MAC + WINDOWS


def run(*args):
    subprocess.run(args, check=True)


def read(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, message):
    if not condition:
        sys.exit(message)


def digest(name):
    return hashlib.sha256((OUT / name).read_bytes()).hexdigest()


def plan():
    require(
        os.environ["GITHUB_REPOSITORY"] == REPO and os.environ["GITHUB_REF_TYPE"] == "tag",
        "Use a version tag in the official repository.",
    )
    require(
        re.fullmatch(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", TAG),
        "Expected a stable vMAJOR.MINOR.PATCH tag.",
    )
    require(
        tomllib.loads(Path("Cargo.toml").read_text())["package"]["version"] == VERSION,
        "The tag must match Cargo.toml.",
    )
    require(Path(f"docs/releases/{VERSION}.md").read_text().strip(), "Missing release notes.")
    require(read("git", "rev-parse", "HEAD") == COMMIT, "Wrong checkout.")
    refs = read(
        "git",
        "ls-remote",
        f"https://github.com/{REPO}.git",
        f"refs/tags/{TAG}",
        f"refs/tags/{TAG}^{{}}",
        "refs/heads/main",
    )
    refs = {ref: value for value, ref in (s.split() for s in refs.splitlines())}
    require(
        refs.get(f"refs/tags/{TAG}^{{}}", refs.get(f"refs/tags/{TAG}")) == COMMIT,
        "Tag no longer points to this commit.",
    )
    if refs.get("refs/heads/main") != COMMIT:
        comparison = read("git", "merge-base", COMMIT, "origin/main")
        require(comparison == COMMIT, "Release commits must belong to main.")
    print(f"Knell {VERSION} · {COMMIT}", flush=True)


def draft():
    releases = json.loads(read("gh", "api", API + "?per_page=100"))
    matches = [r for r in releases if r["tag_name"] == TAG]
    require(
        len(matches) == 1
        and matches[0]["draft"]
        and not matches[0]["prerelease"]
        and matches[0]["target_commitish"] == COMMIT,
        "Expected the signed Mac draft for this exact tag. See docs/releasing.md.",
    )
    return matches[0]


def assets(release):
    values = {a["name"]: a["digest"] for a in release["assets"] if a["state"] == "uploaded"}
    require(len(values) == len(release["assets"]), "Incomplete or duplicate upload.")
    return values


def fetch():
    release = draft()
    staged = assets(release)
    require(
        set(MAC).issubset(staged) and set(staged).issubset(FILES + ["SHA256SUMS"]),
        "Check the draft downloads before publishing.",
    )
    for name in MAC:
        run("gh", "release", "download", TAG, "-R", REPO, "-p", name, "--dir", OUT)
        require(staged[name] == "sha256:" + digest(name), "Mac download differs from the draft.")


def verify():
    for arch, name in zip(("X64", "ARM64"), WINDOWS):
        require(digest(name) == os.environ[f"SHA_{arch}"], f"{arch} installer digest mismatch.")
    disk = OUT / MAC[1]
    team = (
        'anchor apple generic and certificate leaf[subject.OU] = "QP9SJRTA44" '
        "and certificate 1[field.1.2.840.113635.100.6.2.6] "
        "and certificate leaf[field.1.2.840.113635.100.6.1.13]"
    )
    run("codesign", "--verify", "--strict", '-R=identifier "si.wlkr.knell.dmg" and ' + team, disk)
    run("xcrun", "stapler", "validate", disk)
    with tempfile.TemporaryDirectory() as folder:
        run("ditto", "-x", "-k", OUT / MAC[0], folder)
        app = Path(folder) / "Knell.app"
        run("codesign", "--verify", "--deep", "--strict", '-R=identifier "si.wlkr.knell" and ' + team, app)
        run("xcrun", "stapler", "validate", app)
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        require(info["CFBundleShortVersionString"] == VERSION, "Wrong Mac version.")
        require(read("lipo", "-archs", app / "Contents/MacOS/Knell") == "arm64", "Wrong Mac architecture.")
        volume = Path(folder) / "volume"
        run("hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", volume, disk)
        try:
            run("diff", "-qr", app, volume / "Knell.app")
        finally:
            run("hdiutil", "detach", "-quiet", volume)
    (OUT / "SHA256SUMS").write_text("".join(f"{digest(name)}  {name}\n" for name in FILES))


def confirm(release_id, wanted, *, draft):
    for delay in (0, 1, 2, 4, 8):
        time.sleep(delay)
        release = json.loads(read("gh", "api", f"{API}/{release_id}"))
        require(
            release["tag_name"] == TAG
            and release["target_commitish"] == COMMIT
            and not release["prerelease"],
            "Release metadata changed.",
        )
        if release["draft"] == draft and assets(release) == wanted:
            return release
    sys.exit("GitHub has not confirmed the verified downloads. Inspect the release before retrying.")


def publish():
    release = draft()
    staged = assets(release)
    wanted = {name: "sha256:" + digest(name) for name in FILES + ["SHA256SUMS"]}
    require(
        all(wanted.get(name) == sha for name, sha in staged.items()),
        "Refusing to replace existing downloads.",
    )
    for name in WINDOWS + ["SHA256SUMS"]:
        if name not in staged:
            run("gh", "release", "upload", TAG, "-R", REPO, OUT / name)
    confirm(release["id"], wanted, draft=True)
    latest = json.loads(read("gh", "api", API + "/latest"))["tag_name"]
    require(
        tuple(map(int, VERSION.split("."))) > tuple(map(int, latest[1:].split("."))),
        "Refusing to replace a newer release.",
    )
    plan()
    run(
        "gh",
        "release",
        "edit",
        TAG,
        "-R",
        REPO,
        "--draft=false",
        "--latest",
        "--notes-file",
        f"docs/releases/{VERSION}.md",
        "--title",
        f"Knell {VERSION}",
    )
    live = confirm(release["id"], wanted, draft=False)
    print(live["html_url"])


if __name__ == "__main__":
    plan()
    if sys.argv[1:] != ["plan"]:
        {"fetch": fetch, "verify": verify, "publish": publish}[sys.argv[1]]()
