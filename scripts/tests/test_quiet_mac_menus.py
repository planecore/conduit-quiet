"""The Mac's menu bar (Conduit/Quiet/Mac/QuietMacCommands.swift).

A closed window leaves its actions behind for a while. An item that used them
did nothing, with no window there to show it: each one goes through `act`,
which brings the window first.
"""

import re
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2] / "Conduit/Quiet/Mac/QuietMacCommands.swift"
# Read to draw the menu, never to do something.
READ_ONLY = {"agents", "showsAgent", "canGoBack", "takesNewAgents"}


class MenuTests(unittest.TestCase):
    def setUp(self) -> None:
        source = SOURCE.read_text(encoding="utf-8")
        self.commands = source[source.index("struct QuietMacCommands"):]

    def test_no_item_uses_a_windows_actions_itself(self) -> None:
        used = set(re.findall(r"\bactions\?*\.(\w+)", self.commands))
        self.assertTrue(used, "the menus read nothing: has the file changed shape?")
        self.assertEqual(used - READ_ONLY, set())

    def test_what_was_chosen_isnt_dropped_by_a_window_that_just_came_back(self) -> None:
        """Its actions don't know yet whether Hermes takes a new bot, so none is optional."""
        self.assertEqual(re.findall(r"act \{ \$0\.\w+\?", self.commands), [])
        self.assertGreater(len(re.findall(r"act \{ \$0\.", self.commands)), 6)

    def test_act_looks_for_the_window_before_the_actions(self) -> None:
        act = self.commands[self.commands.index("private func act("):]
        self.assertIn("QuietMacMain.shared.isOpen { action(actions) } else { QuietMacMain.shared.bring(", act)


if __name__ == "__main__":
    unittest.main()
