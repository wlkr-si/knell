#!/usr/bin/env python3
import hashlib
import json
import re
import subprocess
import sys
import time
import tomllib
from pathlib import Path

REPOSITORY = "wlkr-si/knell"
URL = f"https://github.com/{REPOSITORY}.git"
TAG = re.compile(r"refs/tags/v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", re.ASCII)


def read(*args):
    return subprocess.check_output(args, text=True, stdin=subprocess.DEVNULL).strip()


def check(*args):
    subprocess.run(args, check=True, stdin=subprocess.DEVNULL)


def find_draft(tag, commit):
    items = json.loads(read("gh", "api", f"repos/{REPOSITORY}/releases?per_page=100"))
    matches = [item for item in items if item["tag_name"] == tag]
    if not matches:
        return None
    draft = matches[0]
    if len(matches) != 1 or not draft["draft"] or draft["prerelease"] or draft["target_commitish"] != commit:
        sys.exit(f"Refusing to replace an existing release for {tag}.")
    return draft


def staged_files(tag, commit, expected, *, complete=False):
    for delay in (0, 1, 2, 4, 8):
        time.sleep(delay)
        draft = find_draft(tag, commit)
        if draft is None:
            continue
        files = draft["assets"]
        if any(
            item["name"] not in expected or (item["digest"] and item["digest"] != expected[item["name"]])
            for item in files
        ):
            sys.exit("Draft assets do not match this Mac build. Nothing published.")
        staged = {
            item["name"]: item["digest"] for item in files if item["state"] == "uploaded" and item["digest"]
        }
        if len(staged) == len(files) and (not complete or staged == expected):
            return staged
    sys.exit(f"GitHub has not confirmed the draft for {tag}. Inspect it, then retry the same push.")


def stage(tag, commit, signer):
    version = tag[1:]
    if read("git", "rev-parse", "HEAD") != commit or read("git", "status", "--porcelain"):
        sys.exit("Tag a clean checkout of the release commit.")
    if read("git", "ls-remote", URL, "refs/heads/main").split()[0] != commit:
        sys.exit("Push main first. Only its current tip can start a Knell release.")
    if tomllib.loads(Path("Cargo.toml").read_text())["package"]["version"] != version:
        sys.exit("The tag must match Cargo.toml.")
    notes = Path(f"docs/releases/{version}.md")
    if not notes.is_file() or not notes.read_text().strip():
        sys.exit(f"Missing release notes in {notes}.")
    existing = find_draft(tag, commit)
    latest = json.loads(read("gh", "api", f"repos/{REPOSITORY}/releases/latest"))["tag_name"]
    if tuple(map(int, version.split("."))) <= tuple(map(int, latest[1:].split("."))):
        sys.exit(f"{tag} must be newer than {latest}.")
    directory = Path("build/release") / version
    record = directory / "source-commit"
    if not directory.exists():
        print(f"Building and notarizing Knell {version} at {commit}…", file=sys.stderr)
        check("./project", "check")
        check(signer, "build")
        if read("git", "rev-parse", "HEAD") != commit or read("git", "status", "--porcelain"):
            sys.exit("The release checkout changed while building.")
        record.write_text(commit + "\n")
    if not record.is_file() or record.read_text().strip() != commit:
        sys.exit(
            f"Cannot reuse {directory} without matching build provenance. Inspect it and move it aside before rebuilding."
        )
    files = [directory / f"Knell-{version}-macos-arm64.{ext}" for ext in ("zip", "dmg")]
    sums = (directory / "SHA256SUMS").read_text().splitlines()
    digests = {file.name: hashlib.sha256(file.read_bytes()).hexdigest() for file in files}
    if set(sums) != {f"{digest}  {name}" for name, digest in digests.items()}:
        sys.exit("The release does not match its local checksums.")
    if not existing:
        check(
            "gh",
            "release",
            "create",
            tag,
            "-R",
            REPOSITORY,
            "--draft",
            "--target",
            commit,
            "--title",
            f"Knell {version}",
            "--notes-file",
            notes,
        )
    expected = {name: "sha256:" + digest for name, digest in digests.items()}
    staged = staged_files(tag, commit, expected)
    for file in files:
        if file.name not in staged:
            check("gh", "release", "upload", tag, "-R", REPOSITORY, file)
    staged_files(tag, commit, expected, complete=True)
    print(f"Verified both signed Mac assets for {tag}. Ready for the release workflow.", file=sys.stderr)


def main():
    folder = Path(__file__).resolve().parent
    if len(sys.argv) == 3 and sys.argv[1] == "--stage":
        tag = sys.argv[2]
        ref = f"refs/tags/{tag}"
        if not TAG.fullmatch(ref) or read("git", "remote", "get-url", "origin") != URL:
            sys.exit("Expected a stable tag in the official repository.")
        commit = read("git", "rev-parse", f"{ref}^{{commit}}")
        remote = read("git", "ls-remote", URL, ref, ref + "^{}").splitlines()
        if not remote or remote[-1].split()[0] != commit:
            sys.exit("The remote tag must already point to this commit.")
        stage(tag, commit, Path.home() / ".config/knell/release")
        return
    config = json.loads((folder / "release.json").read_text())
    push = sys.stdin.buffer.read()
    if config["previous"]:
        subprocess.run([config["previous"], *sys.argv[1:]], input=push, check=True)
    tags = []
    for row in push.decode(errors="surrogateescape").splitlines():
        local, source, remote, previous = row.split()
        if not TAG.fullmatch(remote) or set(source) == {"0"}:
            continue
        if local != remote or set(previous) != {"0"}:
            sys.exit("Push a new local version tag without renaming or replacing it.")
        tags.append((remote.removeprefix("refs/tags/"), read("git", "rev-parse", f"{source}^{{commit}}")))
    if not tags:
        return
    if sys.argv[1:] != ["origin", URL]:
        sys.exit("Use the configured origin remote to release Knell.")
    if len(tags) != 1 or Path.cwd().resolve() != Path(config["root"]):
        sys.exit("Push one release tag at a time from the configured Mac checkout.")
    stage(*tags[0], config["signer"])


if __name__ == "__main__":
    main()
