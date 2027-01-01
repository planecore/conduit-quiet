"""quiet-mac-wording.py and the catalog it reads (Config/Mac/QuietMac.xcstrings)."""

import glob
import json
import plistlib
import re
import tempfile
import unittest
from pathlib import Path

from _util import load_module

wording = load_module("quiet_mac_wording", "quiet-mac-wording.py")
REPO = Path(__file__).resolve().parents[2]
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:@|lld|ld|d|f)")


def write(path: Path, table: dict) -> None:
    with open(path, "wb") as handle:
        plistlib.dump(table, handle, fmt=plistlib.FMT_BINARY)


def read(path: Path) -> dict:
    with open(path, "rb") as handle:
        return plistlib.load(handle)


class MergeTests(unittest.TestCase):
    def bundle(self, tmp: str, languages: dict) -> Path:
        root = Path(tmp)
        for language, tables in languages.items():
            lproj = root / f"{language}.lproj"
            lproj.mkdir()
            for name, table in tables.items():
                write(lproj / f"{name}.strings", table)
        return root

    def run_on(self, root: Path) -> int:
        homes = wording.tables_of(str(root))
        return sum(wording.apply(str(lproj), homes) for lproj in sorted(root.glob("*.lproj")))

    def test_the_macs_wording_goes_under_the_same_key_in_its_table(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.bundle(tmp, {"de": {
                "Voice": {"On this iPhone": "Auf diesem iPhone", "Voice": "Stimme"},
                "Localizable": {"This iPhone": "Dieses iPhone"},
                "InfoPlist": {"On this iPhone": "untouched"},
                "QuietMac": {"On this iPhone": "Auf diesem Mac", "This iPhone": "Dieser Mac"},
            }})

            self.assertEqual(2, self.run_on(root))

            de = root / "de.lproj"
            self.assertEqual({"On this iPhone": "Auf diesem Mac", "Voice": "Stimme"}, read(de / "Voice.strings"))
            self.assertEqual({"This iPhone": "Dieser Mac"}, read(de / "Localizable.strings"))
            self.assertEqual({"On this iPhone": "untouched"}, read(de / "InfoPlist.strings"))
            self.assertTrue((de / "QuietMac.strings").exists())

    def test_the_source_language_gets_a_key_its_table_left_out(self):
        """Xcode leaves "On this iPhone" out of en's table: its words are the key."""
        with tempfile.TemporaryDirectory() as tmp:
            root = self.bundle(tmp, {
                "de": {"Voice": {"On this iPhone": "Auf diesem iPhone"}, "QuietMac": {"On this iPhone": "Auf diesem Mac"}},
                "en": {"Voice": {"Voice": "Voice"}, "Chat": {"Chat": "Chat"}, "QuietMac": {"On this iPhone": "On this Mac"}},
            })

            self.assertEqual(2, self.run_on(root))

            self.assertEqual({"Voice": "Voice", "On this iPhone": "On this Mac"}, read(root / "en.lproj" / "Voice.strings"))
            self.assertEqual({"Chat": "Chat"}, read(root / "en.lproj" / "Chat.strings"))

    def test_a_language_without_the_table_is_left_as_it_is(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.bundle(tmp, {
                "fr": {"Voice": {"On this iPhone": "Sur cet iPhone"}},
                "de": {"Voice": {"On this iPhone": "Auf diesem iPhone"}, "QuietMac": {"On this iPhone": "Auf diesem Mac"}},
            })
            self.assertEqual(1, self.run_on(root))
            self.assertEqual({"On this iPhone": "Sur cet iPhone"}, read(root / "fr.lproj" / "Voice.strings"))

    def test_a_second_run_changes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.bundle(tmp, {"de": {"Voice": {"On this iPhone": "Auf diesem iPhone"}, "QuietMac": {"On this iPhone": "Auf diesem Mac"}}})
            self.assertEqual(1, self.run_on(root))
            self.assertEqual(0, self.run_on(root))


class CatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mac = json.loads((REPO / "Config/Mac/QuietMac.xcstrings").read_text())["strings"]
        cls.upstream = {}
        for path in sorted(glob.glob(str(REPO / "Conduit/**/*.xcstrings"), recursive=True)):
            for key, entry in json.loads(Path(path).read_text())["strings"].items():
                cls.upstream.setdefault(key, entry)

    def test_every_key_is_one_of_upstreams(self):
        gone = [key for key in self.mac if key not in self.upstream]
        self.assertEqual([], gone, "upstream renamed or dropped these: the iPhone's wording shows again")

    def test_every_language_upstream_has_is_here(self):
        for key, entry in self.mac.items():
            theirs = set(self.upstream[key].get("localizations", {})) | {"en"}
            self.assertEqual(theirs, set(entry["localizations"]), key)

    def test_no_value_names_the_iphone_and_each_keeps_its_placeholders(self):
        for key, entry in self.mac.items():
            for language, unit in entry["localizations"].items():
                value = unit["stringUnit"]["value"]
                self.assertNotIn("iPhone", value, f"{language}: {key}")
                self.assertEqual(PLACEHOLDER.findall(key), PLACEHOLDER.findall(value), f"{language}: {key}")
                self.assertEqual("translated", unit["stringUnit"]["state"])

    def test_upstreams_keys_are_plain_strings(self):
        """A key upstream varies by plural lives in a .stringsdict, which the merge doesn't reach."""
        for key in self.mac:
            for language, unit in self.upstream[key].get("localizations", {}).items():
                self.assertIn("stringUnit", unit, f"{language}: {key}")


if __name__ == "__main__":
    unittest.main()
