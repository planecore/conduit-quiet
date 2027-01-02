"""The tool and the routes together, with a stand-in for Hermes' home."""

import base64
import contextlib
import importlib.util
import json
import subprocess
import sys
import tempfile
import time
import types
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest import mock

from fastapi import FastAPI
from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[1]
HOME = [None]

_constants = types.ModuleType("hermes_constants")
_constants.get_hermes_home = lambda: Path(HOME[0])
sys.modules["hermes_constants"] = _constants


def _blocked(path):
    """As Hermes' agent/file_safety.py: its own secrets and any .env."""
    path = Path(path).resolve()
    return "Access denied" if path.name in (".env", "auth.json") else None


_agent, _safety = types.ModuleType("agent"), types.ModuleType("agent.file_safety")
_agent.file_safety = _safety
_safety.get_read_block_error = _blocked
sys.modules.update({"agent": _agent, "agent.file_safety": _safety})


class _SessionDB:
    """What of Hermes' own the plugin asks: one session's row."""

    rows = {}

    def __init__(self, db_path=None, read_only=False):
        assert read_only and db_path == Path(HOME[0]) / "state.db"

    def get_session(self, session_id):
        return self.rows.get(session_id)

    def close(self):
        pass


_state = types.ModuleType("hermes_state")
_state.SessionDB = _SessionDB
sys.modules["hermes_state"] = _state


def _load(name, path, **more):
    spec = importlib.util.spec_from_file_location(name, path, **more)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


plugin = _load("quiet_mail", ROOT / "__init__.py", submodule_search_locations=[str(ROOT)])
api = _load("quiet_mail_api", ROOT / "dashboard" / "plugin_api.py")

app = FastAPI()
app.include_router(api.router)

PHONE, MAC = "phone-0001", "mac-000001"


class Mail(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        HOME[0] = folder.name
        _SessionDB.rows = {}
        self.client = TestClient(app)

    def tool(self, session="chat-1", **args):
        return json.loads(plugin.handle(args, session_id=session, task_id="t"))

    def draft(self, **args):
        answer = self.tool(**{"to": ["Mei Lin <mei@example.com>"], "subject": "Friday", "body": "See you at two.", **args})
        self.assertTrue(answer["ok"], answer)
        return answer["draft_id"]

    def post(self, draft, what, status=200, chat="chat-1", **body):
        answer = self.client.post(f"/drafts/{draft}/{what}", json=body, params={"session": chat})
        self.assertEqual(answer.status_code, status, answer.text)
        return answer.json().get("draft")

    def read(self, draft, *chat):
        answer = self.client.get(f"/drafts/{draft}", params={"session": chat or "chat-1"})
        self.assertEqual(answer.status_code, 200, answer.text)
        return answer.json()["draft"]

    def session(self, name, parent=None, ended=None, **config):
        """One of Hermes' own, which then has a history to look in."""
        (Path(HOME[0]) / "state.db").touch()
        _SessionDB.rows[name] = {"id": name, "parent_session_id": parent, "end_reason": ended, "source": "x",
                                 "model_config": json.dumps({f"_{key}": value for key, value in config.items()}) if config else None}

    # The agent

    def test_it_registers_one_tool_that_says_it_never_sends(self):
        tools, hooks = [], []
        plugin.register(types.SimpleNamespace(
            register_tool=lambda **tool: tools.append(tool), register_hook=lambda name, work: hooks.append(name)))
        self.assertEqual(hooks, ["pre_tool_call"])
        self.assertEqual([tool["name"] for tool in tools], ["quiet_mail_draft"])
        self.assertIn("NEVER sends", tools[0]["schema"]["description"])
        self.assertIn("read --preview", tools[0]["schema"]["description"], "a read that marks nothing")
        manifest = (ROOT / "plugin.yaml").read_text()
        self.assertIn("quiet_mail_draft", manifest)

    def test_a_draft_is_kept_and_says_it_was_not_sent(self):
        answer = self.tool(to=["mei@example.com"], subject="Friday", body="שלום")
        self.assertIn("NOT sent", answer["note"])
        kept = self.read(answer["draft_id"])
        self.assertEqual((kept["state"], kept["revision"], kept["body"]), ("draft", 1, "שלום"))

    def test_everyday_hebrew_has_quotes_in_it(self):
        people = ['שקד בע"מ <a@example.com>', 'ד"ר דנה לוי <b@example.com>', '"שקד בע\\"מ, תל אביב" <c@example.com>', '"Lin, Mei" <d@example.com>']
        path = Path(HOME[0]) / 'דו"ח שנתי.pdf'
        path.write_bytes(b"one")
        draft = self.draft(to=people, subject='דו"ח שנתי', attachments=[str(path)])
        kept = self.read(draft)
        self.assertEqual((kept["to"], kept["subject"], kept["attachments"][0]["name"]), (people, 'דו"ח שנתי', 'דו"ח שנתי.pdf'))
        self.post(draft, "edit", revision=1, to=people[:2], cc=people[2:], bcc=[], subject='דו"ח', body="x", attachments=[0])
        for odd in ('"a" <a@example.com>, "b" <b@example.com>', '"a <a@example.com> <b@example.com>', 'a, b <b@example.com>'):
            self.assertFalse(self.tool(to=[odd], body="x")["ok"], odd)

    def test_changing_one_field_keeps_the_others(self):
        draft = self.draft(cc=["sam@example.com"])
        self.assertEqual(self.tool(draft_id=draft, subject="Saturday")["revision"], 2)
        kept = self.read(draft)
        self.assertEqual((kept["subject"], kept["cc"], kept["body"]), ("Saturday", ["sam@example.com"], "See you at two."))

    def test_what_it_refuses(self):
        for args, word in [
            ({"to": ["mei"]}, "address"), ({"to": ["a@example.com\r\nBcc: b@example.com"]}, "address"), ({"to": ["a@example.com, b@example.com"]}, "address"),
            ({"subject": "a\nBcc: b@example.com"}, "one line"), ({}, "Give the email"),
            ({"draft_id": "draft-../../x"}, "no draft"), ({"draft_id": "draft-00000000000000000000", "body": "x"}, "no draft"),
            ({"attachments": ["/nowhere/at/all"]}, "isn't a file"), ({"attachments": ["relative.txt"]}, "isn't a file"), ({"body": "x" * 200_001}, "characters"),
        ]:
            answer = self.tool(**args)
            self.assertFalse(answer["ok"], args)
            self.assertIn(word, answer["error"])

    def test_the_agent_cannot_say_it_was_sent(self):
        draft = self.draft()
        self.tool(draft_id=draft, state="sent", revision=9, claimed_by=PHONE, body="x")
        self.assertEqual(self.read(draft)["state"], "draft")
        self.assertEqual(self.read(draft)["revision"], 2)

    def test_it_learns_what_the_person_changed_and_decided(self):
        draft = self.draft()
        self.post(draft, "edit", revision=1, to=["mei@example.com"], cc=[], bcc=[], subject="Friday", body="See you at three.", attachments=[])
        answer = self.tool(draft_id=draft)
        self.assertEqual((answer["draft"]["body"], answer["draft"]["edited_by_person"]), ("See you at three.", True))
        self.post(draft, "outcome", device=PHONE, state="declined")
        self.assertEqual(self.tool(draft_id=draft)["state"], "declined")
        self.tool(draft_id=draft, body="Shorter.")
        self.assertEqual(self.read(draft)["state"], "draft")

    # Replies

    LETTER = {
        "message_id": "<9@example.com>", "references": ["<1@example.com>"], "all": False, "from": "Mei Lin <mei@example.com>",
        "to": ["dana@example.com"], "cc": [], "subject": "Kiln", "date": "Fri, 1 Jan 2027 10:00:00 +0000", "quote": "When?\n",
    }

    def test_a_reply_takes_who_and_what_from_the_email(self):
        kept = self.read(self.tool(body="Friday.", reply=self.LETTER)["draft_id"])
        self.assertEqual((kept["to"], kept["subject"]), (["Mei Lin <mei@example.com>"], "Re: Kiln"))
        self.assertEqual((kept["reply"]["message_id"], kept["reply"]["all"], kept["reply"]["quote"]), ("<9@example.com>", False, "When?\n"))
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "subject": "RE: Kiln", "reply_to": "list@example.com"})["draft_id"])
        self.assertEqual((kept["to"], kept["subject"]), (["list@example.com"], "RE: Kiln"))

    def test_a_reply_to_everyone_is_said_and_never_guessed(self):
        self.assertIn("reply.all", self.tool(body="x", reply={**self.LETTER, "all": None})["error"])
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "all": True})["draft_id"])
        self.assertEqual(kept["to"], [], "who everyone is, is for the agent to write and the person to read")

    def test_a_reply_cant_carry_headers(self):
        for change in ({"message_id": "<a@b>\nBcc: x@example.com"}, {"message_id": "<a@b> <c@d>"}, {"message_id": ""}, {"references": ["<a@b>\n<c@d>"]},
                       {"references": ["a@b"]}):
            self.assertFalse(self.tool(body="x", reply={**self.LETTER, **change})["ok"], change)
        kept = self.read(self.tool(body="x", to=["mei@example.com"], reply={
            **self.LETTER, "from": "Mei\r\nBcc: x@example.com", "subject": "Kiln\r\nX: y", "date": "now\n"})["draft_id"])
        self.assertEqual((kept["reply"]["from"], kept["subject"], kept["reply"]["date"]), ("Mei Bcc: x@example.com", "Re: Kiln X: y", "now"))

    def test_the_persons_edit_keeps_what_it_answers(self):
        draft = self.tool(body="Friday.", reply=self.LETTER)["draft_id"]
        self.post(draft, "edit", revision=1, to=["mei@example.com"], cc=[], bcc=[], subject="Kiln", body="x", attachments=[])
        self.assertEqual(self.read(draft)["reply"]["message_id"], "<9@example.com>")

    # Himalaya

    def test_himalaya_reads_and_never_sends(self):
        sends = [
            "himalaya message send < a.eml", "cat a.eml | himalaya template send", "himalaya message reply 42 --all", "himalaya --account work message write",
            "FOO=1 /opt/homebrew/bin/himalaya -a work message forward 4", "cd /tmp && himalaya template reply 42 | sed s/a/b/ | himalaya template send",
            "himalaya send < a", "himalaya message compose --to a@example.com --send", "echo $(himalaya message send < x)", "sudo himalaya write",
            'subprocess.run(["himalaya", "message", "send"], input=mail)', "if true; then himalaya message send; fi",
            "himalaya \\\n  message send < a", "bash -c 'himalaya message send < a'", 'bash -lc "cd /tmp && himalaya message send"', "himalaya message new",
            "himalaya message fwd 3", "himalaya -a list message send", "sudo -u me himalaya message send", "h=himalaya; $h message send",
            "subprocess.run('himalaya message send', shell=True)", "bash <<'X'\nhimalaya message send < a\nX", 'echo "$(himalaya message send < x)"',
        ]
        reads = [
            "himalaya envelope list", "himalaya envelope list subject send", "himalaya message read 42", "himalaya message export 42 --full",
            "himalaya template reply 42", "himalaya template write", "himalaya folder list", "himalaya attachment download 42", "himalaya --version",
            "grep 'himalaya message send' notes.md", "echo send | cat", 'subprocess.run(["himalaya", "envelope", "list", "send"])',
            "cat > notes.md <<'X'\nhimalaya message send is for the person\nX", "himalaya -a write envelope list", "himalaya -f send envelope list",
            "echo 'a; himalaya message send'", "# himalaya message send", "himalaya message send --help", "himalaya message copy 3 send",
            "himalaya message read --preview 4 && echo reply", "himalaya message save < draft.eml", "man himalaya", "himalaya\nsend",
        ]
        call = lambda command: plugin.himalaya.before_tool(tool_name="terminal", args={"command": command}, task_id="t")
        for command in sends:
            self.assertEqual((call(command) or {}).get("action"), "block", command)
            self.assertIn("quiet_mail_draft", call(command)["message"])
        for command in reads:
            self.assertIsNone(call(command), command)
        self.assertIsNone(plugin.himalaya.before_tool(tool_name="x", args=None))
        code = lambda text: plugin.himalaya.before_tool(tool_name="execute_code", args={"code": text})
        self.assertEqual(code('import os\nos.system("himalaya message send < a")')["action"], "block")
        self.assertIsNone(code('notes = """\nhimalaya message send\n"""'))

    HOSTILE = """
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("himalaya", sys.argv[1])
hook = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hook)
most = int(sys.argv[2])
hook.MOST_READ = most
shapes = [
    'run("%s' % (chr(92) * 41), 'run("' + chr(92) * most, "run('" + chr(92) + "a" * most, 'run("' * most, "run('x run(" * most, "run(" + " " * most, "run(command" + " " * most,
    "$(" * most, "$(`" * most, "`" * most, "(" * most, ")" * most, '"$(' * most, "$((" * most, '"' * most, "'" * most, chr(92) * most, chr(92) + chr(10),
    "<<X " * most, "<<X" + chr(10) * most, ("<<X" + chr(10)) * most, "<<" * most, "<<" + " " * most, "<< " * most, "<<'" + "a" * most, "<<'a" * most, "bash <<X" + chr(10) + "x<<X" * most,
    "bash <<X" + chr(10) + ("bash <<Y" + chr(10)) * most, "sudo " * most, "sudo sh " * most, "if " * most, "a=1 " * most, "a" * most, "a=" * most, "h=himalaya " * most,
    "h=himalaya;$h " * most, '"himalaya"' + " " * most, '"himalaya",' * most, '["himalaya", ' * most, '"' + "/" * most, '"' + "a/" * most, "/" * most, ".exe" * most,
    "bash -c 'himalaya x' " * most, "bash -c " + chr(34) + "bash -c " * most, "himalaya " * most, "himalaya -a " * most, "himalaya;" * most, "#" * most, " #" * most,
    chr(10) * most, " " * most, chr(0) * most, "&&|;" * most,
]
worst = 0
for shape in shapes:
    for text in ("himalaya " + shape, shape[:most - 30] + " himalaya message read 4", "himalaya " + shape[:most // 2] + "')" + chr(34) + ")`" + shape[:most // 2]):
        for key in ("command", "code"):
            began = time.perf_counter()
            hook.before_tool(tool_name="terminal", args={key: text[:most]})
            hook.sends(text[:most], is_shell=key == "command")
            worst = max(worst, time.perf_counter() - began)
print(worst)
"""

    def hostile(self, most):
        """The slowest of them all, from a process that can be ended."""
        ran = subprocess.run([sys.executable, "-B", "-c", self.HOSTILE, str(ROOT / "himalaya.py"), str(most)], capture_output=True, text=True, timeout=60)
        self.assertEqual(ran.returncode, 0, ran.stderr)
        return float(ran.stdout)

    def test_no_command_holds_hermes_up(self):
        self.assertLess(self.hostile(plugin.himalaya.MOST_READ), 1)

    def test_a_longer_command_takes_no_more_than_its_share(self):
        """Four times as long. A pattern that goes back over its text would be
        sixteen times as slow."""
        self.assertLess(self.hostile(80_000), 2)

    def test_only_the_beginning_of_a_long_command_is_read(self):
        call = lambda command: plugin.himalaya.before_tool(args={"command": command})
        letter = "himalaya message send <<X\n" + "word " * 100_000
        self.assertEqual(call(letter)["action"], "block")
        self.assertIsNone(call("echo " + "word " * 100_000 + "; himalaya message send"))

    def test_what_goes_wrong_in_the_hook_stops_no_command(self):
        for error in (RecursionError, ValueError, MemoryError):
            with mock.patch.object(plugin.himalaya, "sends", side_effect=error), self.assertLogs(plugin.himalaya.logger):
                self.assertIsNone(plugin.himalaya.before_tool(args={"command": "himalaya envelope list"}))
        for args in (None, [], "himalaya", {"command": None}, {"command": ["himalaya"]}, {"code": 4}):
            self.assertIsNone(plugin.himalaya.before_tool(args=args))

    # Files

    def test_a_file_is_a_copy_from_then_on(self):
        path = Path(HOME[0]) / "plan.txt"
        path.write_bytes(b"one")
        draft = self.draft(attachments=[str(path)])
        path.write_bytes(b"two")
        file = self.read(draft)["attachments"][0]
        self.assertEqual((file["name"], file["size"]), ("plan.txt", 3))
        self.assertNotIn("key", file)
        part = lambda **query: self.client.get(f"/drafts/{draft}/attachments/0", params={"session": "chat-1", **query})
        self.assertEqual(base64.b64decode(part(revision=1).json()["data"]), b"one")
        self.assertEqual(base64.b64decode(part(revision=1, offset=1, length=1).json()["data"]), b"n")
        self.assertEqual(part(revision=2).status_code, 409)
        self.assertEqual(self.client.get(f"/drafts/{draft}/attachments/1", params={"session": "chat-1", "revision": 1}).status_code, 422)

    def test_a_secret_is_no_attachment_whatever_it_is_called(self):
        home = Path(HOME[0])
        (home / ".env").write_text("KEY=1")
        (home / "photo.jpg").symlink_to(home / ".env")
        (home / "album").symlink_to(home)
        for path in (home / ".env", home / "photo.jpg", home / "album" / ".env", home / "album" / "photo.jpg"):
            answer = self.tool(body="x", attachments=[str(path)])
            self.assertFalse(answer["ok"], path)
            self.assertIn("can't be attached", answer["error"])
        self.assertEqual([one for one in (home / "quiet-mail").rglob("*") if one.is_file() and one.name != "drafts.db"], [])

    def test_a_link_goes_by_its_files_own_name(self):
        home = Path(HOME[0])
        (home / "payroll.xlsx").write_bytes(b"one")
        (home / "photo.jpg").symlink_to(home / "payroll.xlsx")
        self.assertEqual(self.read(self.draft(attachments=[str(home / "photo.jpg")]))["attachments"][0]["name"], "payroll.xlsx")

    def test_without_hermes_rule_no_file_is_taken(self):
        path = Path(HOME[0]) / "a.txt"
        path.write_bytes(b"one")
        with mock.patch.dict(sys.modules, {"agent.file_safety": None}):
            self.assertIn("none can be attached", self.tool(body="x", attachments=[str(path)])["error"])
        with mock.patch.object(_safety, "get_read_block_error", side_effect=RuntimeError):
            self.assertFalse(self.tool(body="x", attachments=[str(path)])["ok"])

    def test_files_over_the_limit_leave_nothing(self):
        path = Path(HOME[0]) / "large"
        path.write_bytes(b"123456")
        with mock.patch.object(plugin.drafts, "MOST_BYTES", 10):
            self.assertIn("MB", self.tool(body="x", attachments=[str(path), str(path)])["error"])
        self.assertEqual([one for one in (Path(HOME[0]) / "quiet-mail" / "files").rglob("*") if one.is_file()], [])

    def test_the_person_can_take_a_file_off(self):
        paths = []
        for name in ("a.txt", "b.txt"):
            paths.append(str(Path(HOME[0]) / name))
            Path(paths[-1]).write_text(name)
        draft = self.draft(attachments=paths)
        self.post(draft, "edit", revision=1, to=[], cc=[], bcc=[], subject="", body="", attachments=[1])
        self.assertEqual([one["name"] for one in self.read(draft)["attachments"]], ["b.txt"])
        self.assertEqual(len(list((Path(HOME[0]) / "quiet-mail" / "files" / draft).iterdir())), 1)

    # The turn to send

    def test_only_the_version_that_was_shown_can_be_sent(self):
        draft = self.draft()
        self.tool(draft_id=draft, to=["someone.else@example.com"])
        self.post(draft, "claim", 409, revision=1, device=PHONE)
        self.assertEqual(self.post(draft, "claim", revision=2, device=PHONE)["state"], "sending")

    def test_one_device_at_a_time_however_close(self):
        draft = self.draft()
        devices = [f"device-{number:04}" for number in range(12)]
        with ThreadPoolExecutor(12) as pool:
            codes = list(pool.map(lambda one: self.client.post(f"/drafts/{draft}/claim", params={"session": "chat-1"}, json={"revision": 1, "device": one}).status_code, devices))
        self.assertEqual(sorted(codes), [200] + [409] * 11)

    def test_a_draft_on_its_way_or_sent_stays_as_it_is(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.assertIn("right now", self.tool(draft_id=draft, body="x")["error"])
        self.post(draft, "edit", 409, revision=1, to=[], cc=[], bcc=[], subject="", body="", attachments=[])
        self.post(draft, "outcome", 409, device=MAC, state="sent")
        self.post(draft, "outcome", device=PHONE, state="sent")
        self.assertIn("was sent", self.tool(draft_id=draft, body="x")["error"])
        self.post(draft, "claim", 409, revision=1, device=PHONE)
        self.post(draft, "claim", 409, revision=1, device=MAC, again=True)
        self.post(draft, "outcome", 409, device=PHONE, state="declined")
        self.post(draft, "outcome", 409, device=PHONE, state="draft")
        self.assertEqual(self.read(draft)["state"], "sent")

    def test_a_failed_send_gives_the_turn_back(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.assertEqual(self.post(draft, "outcome", device=PHONE, state="draft")["state"], "draft")
        self.post(draft, "claim", revision=1, device=MAC)

    @contextlib.contextmanager
    def later(self, minutes, steady=None):
        """What the computer's clocks say from now on."""
        wall, still = time.time(), time.monotonic()
        with mock.patch.object(time, "time", lambda: wall + minutes * 60), \
                mock.patch.object(time, "monotonic", lambda: still + (minutes if steady is None else steady) * 60):
            yield

    def test_a_slow_send_keeps_its_turn(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        for minutes in (9, 18, 27):
            with self.later(minutes):
                self.assertEqual(self.read(draft)["state"], "sending")
                self.post(draft, "claim", 409, revision=1, device=MAC)
                self.post(draft, "claim", 409, revision=1, device=MAC, again=True)
                self.post(draft, "renew", device=PHONE)
        with self.later(28):
            self.post(draft, "renew", device=PHONE, last=True)
            self.post(draft, "outcome", device=PHONE, state="sent")

    def test_one_that_went_silent_early_sent_nothing_and_never_will(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        with self.later(11):
            self.assertEqual(self.read(draft)["state"], "draft", "it never asked for its last line")
            self.post(draft, "renew", 409, device=PHONE)
            self.post(draft, "claim", revision=1, device=MAC)
            # Awake again, in the middle of it.
            self.post(draft, "renew", 409, device=PHONE, last=True)
            self.post(draft, "outcome", 409, device=PHONE, state="sent")
            self.post(draft, "outcome", 409, device=PHONE, state="draft")
            self.post(draft, "renew", device=MAC, last=True)
            self.assertEqual(self.post(draft, "outcome", device=MAC, state="sent")["claimed_by"], MAC)

    def test_one_that_went_silent_at_its_last_line_may_have_gone(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "renew", device=PHONE, last=True)
        self.post(draft, "claim", 409, revision=1, device=PHONE)
        with self.later(11):
            self.assertEqual(self.read(draft)["state"], "uncertain")
            self.post(draft, "claim", 409, revision=1, device=MAC)
            self.assertEqual(self.post(draft, "claim", revision=1, device=MAC, again=True)["claimed_by"], MAC)
            # The first one did go: the second is stopped before its last line.
            self.assertEqual(self.post(draft, "outcome", device=PHONE, state="sent")["state"], "sent")
            self.post(draft, "renew", 409, device=MAC, last=True)
            self.post(draft, "outcome", 409, device=MAC, state="uncertain")
            self.assertEqual(self.read(draft)["state"], "sent")

    def test_another_try_that_fails_says_nothing_of_the_first(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "renew", device=PHONE, last=True)
        self.post(draft, "outcome", device=PHONE, state="uncertain")
        self.post(draft, "claim", revision=1, device=MAC, again=True)
        self.assertEqual(self.post(draft, "outcome", device=MAC, state="draft")["state"], "uncertain")
        self.post(draft, "claim", revision=1, device=MAC, again=True)
        with self.later(11):
            self.assertEqual(self.read(draft)["state"], "uncertain", "nor one that went silent")

    def test_the_last_line_that_did_not_go_gives_the_turn_back(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "renew", device=PHONE, last=True)
        self.assertEqual(self.post(draft, "outcome", device=PHONE, state="draft")["state"], "draft")
        self.post(draft, "claim", revision=1, device=MAC)

    def test_a_clock_that_was_set_takes_nobodys_turn(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        with self.later(600, steady=1):
            self.assertEqual(self.read(draft)["state"], "sending")
        with self.later(1, steady=600):
            self.assertEqual(self.read(draft)["state"], "sending")
        with self.later(11, steady=-10 ** 6):
            self.assertEqual(self.read(draft)["state"], "draft", "the computer was started again: only one clock is left")

    def test_an_uncertain_one_is_settled_by_its_device(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "outcome", device=PHONE, state="uncertain")
        self.assertIn("may have been sent", self.tool(draft_id=draft, body="x")["error"])
        self.post(draft, "outcome", device=PHONE, state="sent")
        self.assertEqual(self.read(draft)["state"], "sent")

    def test_the_person_can_say_it_did_arrive_from_any_device(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "outcome", 409, device=MAC, state="sent")
        self.post(draft, "outcome", device=PHONE, state="uncertain")
        self.post(draft, "outcome", 409, device=MAC, state="draft")
        self.assertEqual(self.post(draft, "outcome", device=MAC, state="sent")["state"], "sent")
        self.post(draft, "claim", 409, revision=1, device=PHONE, again=True)

    # Whose draft it is

    def refused(self, draft, chat):
        """Every way to it, from another chat."""
        secret = ("someone@example.com", "See you")
        for path in ("", "/attachments/0?revision=1"):
            answer = self.client.get(f"/drafts/{draft}{path}", params={"session": chat, "revision": 1})
            self.assertEqual(answer.status_code, 403, path)
            self.assertFalse([one for one in secret if one in answer.text])
        people = {"to": [], "cc": [], "bcc": [], "subject": "", "body": "", "attachments": []}
        for what, body in (("edit", {"revision": 1, **people}), ("claim", {"revision": 1, "device": MAC}), ("renew", {"device": MAC}),
                           ("outcome", {"device": MAC, "state": "sent"})):
            self.post(draft, what, 403, chat=chat, **body)
        for change in ({}, {"body": "x"}, {"to": ["x@example.com"]}):
            answer = self.tool(chat, draft_id=draft, **change)
            self.assertFalse(answer["ok"])
            self.assertIn("another chat", answer["error"])
            self.assertEqual(answer["state"], "draft", "how it stands is no secret: a work reports to the main chat")
            self.assertFalse([one for one in secret if one in json.dumps(answer)])

    def test_another_chat_cant_read_change_or_send_it(self):
        draft = self.draft(bcc=["someone@example.com"])
        self.refused(draft, "chat-2")
        self.session("chat-1")
        self.session("chat-2")
        self.refused(draft, "chat-2")
        kept = self.read(draft)
        self.assertEqual((kept["revision"], kept["bcc"], kept["begun"]), (1, ["someone@example.com"], ""))
        self.assertEqual(self.client.get(f"/drafts/{draft}").status_code, 422, "nor can nobody")
        self.assertFalse(self.tool(None, draft_id=draft)["ok"])

    def test_a_chat_goes_on_under_a_new_id(self):
        self.session("chat-1", ended="compression")
        self.session("chat-1b", "chat-1", ended="compression")
        self.session("chat-1c", "chat-1b")
        draft = self.draft()
        self.assertEqual(self.read(draft, "chat-1c")["begun"], "")
        self.assertTrue(self.tool("chat-1c", draft_id=draft, body="x")["ok"])
        self.assertEqual(self.read(draft, "a-runtime-id", "chat-1b")["revision"], 2)
        later = self.draft(session="chat-1c")
        self.assertEqual(self.read(later)["begun"], "", "a device that hasn't heard of the new id yet")
        found = self.client.get("/drafts", params={"session": "chat-1b"}).json()["drafts"]
        self.assertEqual([one["id"] for one in found], [later, draft])

    def test_a_branch_and_a_chat_begun_anew_are_others(self):
        self.session("chat-1", ended="compression")
        draft = self.draft(bcc=["someone@example.com"])
        for name, more in (("branch", {"branched_from": "chat-1"}), ("anew", {"reset_from": "chat-1"})):
            self.session(name, "chat-1", **more)
            self.refused(draft, name)
        self.session("chat-1", ended="session_reset")
        self.session("after", "chat-1")
        self.refused(draft, "after")

    def test_a_side_task_works_for_its_chat(self):
        self.session("chat-1", ended="compression")
        self.session("chat-1b", "chat-1")
        self.session("task", "chat-1", ended="compression", delegate_from="chat-1")
        self.session("task-b", "task", delegate_from="chat-1")
        self.session("chat-2")
        draft = self.draft(session="task", bcc=["someone@example.com"])
        self.assertEqual(self.read(draft, "chat-1b")["begun"], "task")
        self.assertEqual(self.read(draft, "task-b")["begun"], "")
        self.assertEqual(self.tool("chat-1b", draft_id=draft)["draft"]["bcc"], ["someone@example.com"])
        self.assertEqual(self.tool("chat-1b", draft_id=draft, body="x")["revision"], 2)
        self.assertEqual(self.read(draft, "chat-1")["begun"], "task", "a change doesn't make it the chat's")
        self.assertEqual(self.client.get("/drafts", params={"session": "chat-1b"}).json()["drafts"], [], "its card is where it was changed")
        self.assertEqual(self.read(self.draft(), "task")["begun"], "chat")
        self.refused(self.draft(session="task", bcc=["someone@example.com"]), "chat-2")

    def test_one_without_a_chat_is_the_persons_alone(self):
        draft = self.draft(session=None)
        self.assertEqual(self.read(draft)["begun"], "unknown")
        self.assertFalse(self.tool("chat-1", draft_id=draft)["ok"])
        self.assertTrue(self.tool(None, draft_id=draft)["ok"], "a Hermes that names no chats")
        self.assertEqual(self.client.get("/drafts", params={"session": "chat-1"}).json()["drafts"], [])

    def test_while_hermes_cant_say_nothing_is_shown(self):
        self.session("chat-1")
        draft = self.draft()
        with mock.patch.object(_SessionDB, "get_session", side_effect=OSError):
            self.assertEqual(self.client.get(f"/drafts/{draft}", params={"session": "chat-2"}).status_code, 503)
            self.assertIn("right now", self.tool("chat-2", draft_id=draft)["error"])
            self.assertEqual(self.read(draft)["begun"], "", "its own id needs no looking up")

    def test_what_is_only_kept_here_stays_here(self):
        draft = self.draft()
        self.post(draft, "claim", revision=1, device=PHONE)
        self.assertFalse({"heard", "handed", "key"} & set(self.read(draft)))

    # The rest

    def test_a_chats_drafts_newest_first(self):
        first, second = self.draft(), self.draft()
        self.draft(session="chat-2")
        found = self.client.get("/drafts", params={"session": ["chat-1", "other"]}).json()["drafts"]
        self.assertEqual([one["id"] for one in found], [second, first])

    def test_a_draft_that_is_gone_is_not_a_plugin_that_is_gone(self):
        self.assertEqual(self.client.get("/drafts/draft-00000000000000000000", params={"session": "chat-1"}).status_code, 410)

    def test_old_drafts_go(self):
        draft = self.draft()
        with mock.patch.object(plugin.drafts, "KEPT", -1):
            self.draft()
        self.assertEqual(self.client.get(f"/drafts/{draft}", params={"session": "chat-1"}).status_code, 410)

    def test_nobody_else_on_the_computer_can_read_them(self):
        self.draft()
        folder = Path(HOME[0]) / "quiet-mail"
        self.assertEqual(folder.stat().st_mode & 0o077, 0)
        self.assertEqual((folder / "drafts.db").stat().st_mode & 0o077, 0)

    def test_nothing_here_can_send(self):
        routes = {(method, route.path) for route in api.router.routes for method in route.methods}
        self.assertEqual({path for method, path in routes if method == "POST"},
                         {f"/drafts/{{draft_id}}/{what}" for what in ("edit", "claim", "renew", "outcome")})
        for file in ("__init__.py", "drafts.py", "himalaya.py", "dashboard/plugin_api.py"):
            text = (ROOT / file).read_text()
            for word in ("smtplib", "imaplib", "urllib", "socket", "subprocess", "requests"):
                self.assertNotIn(word, text)


if __name__ == "__main__":
    unittest.main()
