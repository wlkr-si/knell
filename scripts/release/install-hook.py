import json
import os
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

if sys.version_info < (3, 11) or sys.platform != "darwin":
    sys.exit("Use Python 3.11 or newer on the signing Mac.")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


root = Path(git("rev-parse", "--show-toplevel")).resolve()
signer = Path.home() / ".config/knell/release"
if not signer.is_file() or not os.access(signer, os.X_OK):
    sys.exit(f"Set up {signer} first.")
url = "https://github.com/wlkr-si/knell.git"
if git("remote", "get-url", "origin") != url or git("remote", "get-url", "--push", "--all", "origin") != url:
    sys.exit("Only install in the official Knell checkout.")
hooks = Path(git("rev-parse", "--path-format=absolute", "--git-common-dir")) / "knell-hooks"
prior = Path(git("rev-parse", "--path-format=absolute", "--git-path", "hooks")).resolve()
if hooks.exists():
    sys.exit(f"{hooks} already exists. Review the local hook before reinstalling.")
previous = prior / "pre-push"
if previous.exists() and not os.access(previous, os.X_OK):
    sys.exit("Check the existing pre-push hook before continuing.")
hooks.mkdir(mode=0o700)
if prior.exists():
    for entry in prior.iterdir():
        if entry.name != "pre-push" and entry.is_file() and os.access(entry, os.X_OK):
            proxy = hooks / entry.name
            proxy.write_text(f'#!/bin/sh\nexec {shlex.quote(str(entry))} "$@"\n')
            proxy.chmod(0o700)
config = {"root": str(root), "signer": str(signer), "previous": str(previous) if previous.exists() else None}
(hooks / "release.json").write_text(json.dumps(config))
source = Path(__file__).with_name("pre-push.py").read_text()
target = hooks / "pre-push"
python = shutil.which("python3")
if not python or not Path(python).samefile(sys.executable):
    python = sys.executable
target.write_text(f"#!{python} -I\n" + source.split("\n", 1)[1])
target.chmod(0o700)
subprocess.run(["git", "config", "--local", "core.hooksPath", str(hooks)], check=True)
print(f"Enabled version tag preparation in {root}. Other hooks still use {prior}.")
