"""On a Mac the app shares its first Keychain group with its widgets and
notifications, for the sign-in. The mail password has a group of its own, and
only the app may open it."""

import plistlib
import unittest
from pathlib import Path

MAC = Path(__file__).resolve().parents[2] / "Config/Mac"
MAIL = "$(AppIdentifierPrefix)$(QUIET_BUNDLE_ID).mail"


class QuietMailKeychainTests(unittest.TestCase):
    def test_only_the_app_opens_the_mail_group(self):
        def groups(name):
            return plistlib.loads((MAC / "Entitlements" / name).read_bytes()).get("keychain-access-groups", [])

        app = groups("App.entitlements")
        self.assertIn(MAIL, app)
        # What names no group goes to the first: the sign-in, which is shared.
        self.assertNotEqual(app[0], MAIL)
        others = [path.name for path in (MAC / "Entitlements").glob("*.entitlements") if path.name != "App.entitlements"]
        self.assertTrue(others)
        for name in others:
            self.assertNotIn(MAIL, groups(name), name)

    def test_the_app_is_told_its_name(self):
        self.assertEqual(plistlib.loads((MAC / "Info.plist").read_bytes())["QuietMailKeychainGroup"], MAIL)


if __name__ == "__main__":
    unittest.main()
