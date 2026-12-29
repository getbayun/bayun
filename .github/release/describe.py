# SPDX-License-Identifier: MPL-2.0
"""Writes app.json, which tells the app about a new version (ADR-0088).

Usage: describe.py versions <tag>
       describe.py describe <tag> <list of packages> [<app.json of the latest release>]
"""

import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

# The name of the app and the repository with its releases.
STABLE = ("com.getbayun.app", "getbayun/bayun")
DEV = ("com.getbayun.app.dev", "getbayun/bayun-dev")
LANGUAGES = {"en", "pl"}
VERSION = re.compile(r"\d+\.\d+\.\d+")


def check_versions(tag, cargo, pubspec, notes):
    """The server, the app and the list of changes have to be from the same version."""
    versions = {
        "Cargo.toml": tomllib.loads(cargo)["workspace"]["package"]["version"],
        "pubspec.yaml": re.search(r"^version: (.*)\+\d+$", pubspec, re.MULTILINE)[1],
        "release.json": notes["version"],
    }
    for file, version in versions.items():
        if tag != f"v{version}":
            sys.exit(f"The tag is {tag}, but {file} has the version {version}")
    oldest = notes["oldestServer"]
    if not VERSION.fullmatch(oldest) or numbers(oldest) > numbers(tag[1:]):
        sys.exit(f"The oldest server can't be {oldest}")
    if set(notes["changes"]) != LANGUAGES or not all(notes["changes"].values()):
        sys.exit(f"The changes have to be in these languages: {', '.join(sorted(LANGUAGES))}")


def numbers(version):
    return [int(part) for part in version.split(".")]


def early_notes(tag, notes):
    """An early version tells the titles of the changes since the last stable one (ADR-0094)."""
    stable = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*")
    titles = git("log", "--max-count=20", "--format=%s", f"{stable}..HEAD").splitlines()
    return {
        "version": tag[1:],
        "commit": git("rev-parse", "HEAD"),
        "oldestServer": notes["oldestServer"],
        # Without the number of the pull request.
        "changes": {"en": [re.sub(r" \(#\d+\)$", "", title) for title in titles]},
    }


def git(*arguments):
    return subprocess.check_output(["git", *arguments], text=True).strip()


def describe(tag, packages, notes, latest=None):
    expected, repository = DEV if "-dev." in tag else STABLE
    files = f"https://github.com/{repository}/releases/download/{tag}"
    android = {}
    for line in packages.splitlines():
        abi, app, version, code = line.split()
        if app != expected or tag != f"v{version}":
            sys.exit(f"The package for {abi} is {app} {version}")
        old = latest["android"].get(abi) if latest else None
        if old and int(code) <= old["versionCode"]:
            sys.exit(f"The version code {code} has to be larger than {old['versionCode']}")
        android[abi] = {"versionCode": int(code), "url": f"{files}/bayun-{version}-{abi}.apk"}
    return {**notes, "android": android}


if __name__ == "__main__":
    command, tag, *paths = sys.argv[1:]
    client = Path("apps/client")
    notes = json.loads((client / "release.json").read_text(encoding="utf-8"))
    if command == "versions":
        cargo, pubspec = Path("Cargo.toml"), client / "pubspec.yaml"
        check_versions(tag, cargo.read_text(), pubspec.read_text(encoding="utf-8"), notes)
    else:
        packages, *latest = [Path(path).read_text(encoding="utf-8") for path in paths]
        if "-dev." in tag:
            notes = early_notes(tag, notes)
        result = describe(tag, packages, notes, *map(json.loads, latest))
        json.dump(result, sys.stdout, indent=2, ensure_ascii=False)
        print()
