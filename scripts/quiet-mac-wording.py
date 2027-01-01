#!/usr/bin/env python3
"""Give the built Mac app the Mac's wording.

Upstream's strings name the iPhone ("On this iPhone", "iPhone Settings").
Config/Mac/QuietMac.xcstrings holds the Mac's wording for the ones a Mac
shows, under upstream's own keys and in every language. Xcode compiles it
to QuietMac.strings in each lproj; the Mac target runs this as its last
build phase, which puts each of its values under the same key in the tables
that hold that key (in the source language too, whose tables leave out a
key that is its own words). Every lookup then finds the Mac's wording, with no
code at run time, and upstream's catalogs stay as they are. QuietMac.strings
stays in the app, so a build that compiles one table again is patched again.

A key upstream renames or drops is simply no longer matched, and the
iPhone's wording shows again: scripts/tests/test_quiet_mac_wording.py
fails on such a key, so it is seen.

Usage (Xcode build phase):
  quiet-mac-wording.py --bundle "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
"""

from __future__ import annotations

import argparse
import os
import plistlib
import subprocess
import sys

MAC_TABLE = "QuietMac.strings"
# Read by the system, not looked up by key.
LEFT_ALONE = {MAC_TABLE, "InfoPlist.strings", "AppShortcuts.strings"}


def read_strings(path: str) -> dict:
    """A compiled table is a binary property list; an old-style one is text."""
    with open(path, "rb") as handle:
        data = handle.read()
    try:
        return plistlib.loads(data)
    except Exception:
        converted = subprocess.run(
            ["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True, check=True
        ).stdout
        return plistlib.loads(converted)


def tables_of(bundle: str) -> dict:
    """Which tables hold each key, in any language. The source language's own
    tables leave out a key whose words are the key itself."""
    homes: dict = {}
    for name in sorted(os.listdir(bundle)):
        lproj = os.path.join(bundle, name)
        if not name.endswith(".lproj") or not os.path.isfile(os.path.join(lproj, MAC_TABLE)):
            continue
        mac = read_strings(os.path.join(lproj, MAC_TABLE))
        for table in sorted(os.listdir(lproj)):
            if not table.endswith(".strings") or table in LEFT_ALONE:
                continue
            for key in read_strings(os.path.join(lproj, table)):
                if key in mac:
                    homes.setdefault(key, set()).add(table)
    return homes


def apply(lproj: str, homes: dict) -> int:
    """Puts one language's Mac wording into its tables. Returns how many values changed."""
    mac_path = os.path.join(lproj, MAC_TABLE)
    if not os.path.isfile(mac_path):
        return 0
    mac = read_strings(mac_path)
    by_table: dict = {}
    for key, value in mac.items():
        for table in homes.get(key, ()):
            by_table.setdefault(table, {})[key] = value
    changed = 0
    for name, words in sorted(by_table.items()):
        path = os.path.join(lproj, name)
        table = read_strings(path) if os.path.isfile(path) else {}
        hits = {key: value for key, value in words.items() if table.get(key) != value}
        if not hits:
            continue
        table.update(hits)
        with open(path, "wb") as handle:
            plistlib.dump(table, handle, fmt=plistlib.FMT_BINARY)
        changed += len(hits)
    return changed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", required=True, help="the built app's resources folder")
    args = parser.parse_args()
    if not os.path.isdir(args.bundle):
        print(f"quiet-mac-wording: no bundle at {args.bundle}", file=sys.stderr)
        return 1
    homes = tables_of(args.bundle)
    total = 0
    for name in sorted(os.listdir(args.bundle)):
        if name.endswith(".lproj"):
            total += apply(os.path.join(args.bundle, name), homes)
    print(f"quiet-mac-wording: {total} values")
    return 0


if __name__ == "__main__":
    sys.exit(main())
