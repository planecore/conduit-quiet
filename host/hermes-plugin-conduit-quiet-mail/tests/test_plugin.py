"""The tool and the routes together, with a stand-in for Hermes' home."""

import base64
import contextlib
import importlib.util
import json
import os
import shutil
import sqlite3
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
# Hermes' home, the person's, the chat's working folder, and its terminal.
HOME, PERSON, WORK, TERMINAL = [None], [None], [None], ["local"]


def _module(name, **has):
    module = sys.modules[name] = types.ModuleType(name)
    vars(module).update(has)
    return module


_module("hermes_constants", get_hermes_home=lambda: Path(HOME[0]), get_default_hermes_root=lambda: Path(PERSON[0]) / ".hermes",
        get_real_home=lambda: str(PERSON[0]), get_subprocess_home=lambda: None)
_module("agent")
# As Hermes' own, for the two names the tests have.
_safety = _module("agent.file_safety", get_read_block_error=lambda path: "Access denied" if Path(path).name == "blocked.txt" else None,
                  get_write_denied_error=lambda path: {"held.txt": "a protected file", "far.txt": "outside HERMES_WRITE_SAFE_ROOT"}.get(Path(path).name),
                  is_write_approval_required=lambda path: Path(path).name == "asks.txt")
_module("agent.runtime_cwd", resolve_agent_cwd=lambda: Path(WORK[0]))
_module("tools")
_module("tools.terminal_tool", resolve_task_overrides=lambda key: {})
_module("tools.file_tools_paths", _terminal_env_type_for_task=lambda task: TERMINAL[0])
_module("tools.credential_files", get_cache_directory_mounts=lambda container_base: [
    {"host_path": str(Path(HOME[0]) / one), "container_path": f"{container_base}/{one}"} for one in ("cache/documents", "cache/web")])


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
        top = Path(os.path.realpath(folder.name))
        PERSON[0], WORK[0] = self.home, self.work = top / "person", top / "work"
        HOME[0] = self.hermes = self.home / ".hermes"
        # Where the person keeps what they send.
        self.docs = self.home / "Documents"
        TERMINAL[0] = "local"
        for one in (self.hermes, self.work, self.docs):
            one.mkdir(parents=True)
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
        self.assertLessEqual(len(tools[0]["schema"]["description"].split(". ")[0]), 59, "what Hermes lists of it")
        self.assertIn("read --preview", tools[0]["schema"]["description"], "a read that marks nothing")
        self.assertLess(len(json.dumps(tools[0]["schema"])), 3200, "every chat carries it")
        manifest = (ROOT / "plugin.yaml").read_text()
        self.assertIn("quiet_mail_draft", manifest)
        self.assertIn(f'version: "{json.loads((ROOT / "dashboard" / "manifest.json").read_text())["version"]}"', manifest)

    def test_a_draft_is_kept_and_says_it_was_not_sent(self):
        answer = self.tool(to=["mei@example.com"], subject="Friday", body="שלום")
        self.assertIn("NOT sent", answer["note"])
        kept = self.read(answer["draft_id"])
        self.assertEqual((kept["state"], kept["revision"], kept["body"]), ("draft", 1, "שלום"))

    def test_everyday_hebrew_has_quotes_in_it(self):
        people = ['שקד בע"מ <a@example.com>', 'ד"ר דנה לוי <b@example.com>', '"שקד בע\\"מ, תל אביב" <c@example.com>', '"Lin, Mei" <d@example.com>']
        path = self.docs / 'דו"ח שנתי.pdf'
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
            ({"attachments": ["~/Documents/nothing.txt"]}, "no file"), ({"attachments": ["relative.txt"]}, "whole path"), ({"body": "x" * 200_001}, "characters"),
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
        self.assertEqual((kept["reply"]["message_id"], kept["reply"]["all"], kept["reply"]["quote"]), ("<9@example.com>", False, "When?"))
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "subject": "RE: Kiln", "reply_to": "list@example.com"})["draft_id"])
        self.assertEqual((kept["to"], kept["subject"]), (["list@example.com"], "RE: Kiln"))

    def test_no_ids_but_the_answered_one_are_kept(self):
        """Nobody reads them, and there is room in them for pages of text."""
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "references": [f"<{'x' * 290}@b>"] * 20})["draft_id"])
        self.assertEqual((kept["reply"]["message_id"], kept["reply"]["references"]), ("<9@example.com>", []))
        self.assertNotIn("references", json.dumps(plugin.SCHEMA))

    def test_a_reply_to_everyone_is_said_and_never_guessed(self):
        self.assertIn("reply.all", self.tool(body="x", reply={**self.LETTER, "all": None})["error"])
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "all": True})["draft_id"])
        self.assertEqual(kept["to"], [], "who everyone is, is for the agent to write and the person to read")

    def test_a_reply_cant_carry_headers(self):
        for change in ({"message_id": "<a@b>\nBcc: x@example.com"}, {"message_id": "<a@b> <c@d>"}, {"message_id": ""}):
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
        path = self.docs / "plan.txt"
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
        home = self.docs
        (home / ".env").write_text("KEY=1")
        (home / "photo.jpg").symlink_to(home / ".env")
        (home / "album").symlink_to(home)
        for path in (home / ".env", home / "photo.jpg", home / "album" / ".env", home / "album" / "photo.jpg"):
            self.not_taken(path)

    def not_taken(self, path, words="can't be attached"):
        before = self.copies()
        answer = self.tool(body="x", attachments=[str(path)])
        self.assertFalse(answer["ok"], path)
        self.assertIn(words, answer["error"], path)
        self.assertEqual(self.copies(), before)
        return answer["error"]

    def copies(self):
        return sorted((self.hermes / "quiet-mail" / "files").glob("draft-*/*"))

    def file(self, path, data=b"one"):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def taken(self, path):
        return self.read(self.draft(attachments=[str(path)]))["attachments"][0]["name"]

    def test_it_takes_files_from_where_the_chat_works_and_people_keep_theirs(self):
        for path in (self.docs / "plan.pdf", self.home / "Downloads" / "2027" / "invoice.pdf", self.home / "desktop" / "notes.txt", self.home / "Videos" / "a.mov",
                     self.home / "Pictures" / "Screenshot at 5.03\u202fPM.png", self.work / "out" / "chart.png", self.work / ".hermes" / "attachments" / "sent.pdf",
                     self.hermes / "cache" / "images" / "made.png", self.hermes / "document_cache" / "sent.docx", self.hermes / "attachments" / "a" / "b.txt",
                     self.hermes / "workspace" / "report.pdf", self.hermes / "home" / "Documents" / "a.txt", self.docs / "id_card.pdf", self.docs / "token-ring.pdf",
                     self.docs / "far.txt", self.docs / "monkey.txt", self.docs / "secretary.csv"):
            self.assertEqual(self.taken(self.file(path)), path.name)
        self.file(self.docs / "here.txt")
        self.assertEqual(self.taken("~/Documents/here.txt"), "here.txt")

    def test_the_home_itself_is_not_such_a_place(self):
        loose = [self.file(self.home / one) for one in ("notes.txt", "my passwords.txt", "dump.sql", "Documents.zip", "backup/all.tar", "code/app/main.py", "Library/a.txt",
                                                        "Dropbox/a.txt", "Library/Documents/a.txt")]
        loose += [self.file(self.hermes / "home" / "notes.txt")]
        for work in (self.work, self.home, self.home.parent / "PERSON"):
            WORK[0] = work
            for path in loose:
                self.not_taken(path)
            self.assertEqual(self.taken(self.file(self.docs / "a.txt")), "a.txt")
        # Unless the chat was given one of its folders to work in.
        WORK[0] = self.home / "code"
        self.assertEqual(self.taken(self.home / "code" / "app" / "main.py"), "main.py")
        for path in (self.home / "notes.txt", self.file(self.home / "code" / ".git" / "config")):
            self.not_taken(path)
        WORK[0] = self.home / "Library"
        self.not_taken(self.home / "Library" / "a.txt")

    def test_it_takes_none_from_anywhere_else(self):
        other = self.home.parent / "other"
        outside = ["/etc/passwd", "/proc/self/environ", "/dev/zero", "/dev/stdin", "/", str(self.home), self.file(other / "a.txt")]
        hidden = [self.home / ".ssh" / "config", self.home / ".config" / "himalaya" / "config.toml", self.home / "code" / ".git" / "config",
                  self.work / ".cache" / "a.txt", self.home / "Library" / "Messages" / "chat", self.work / ".hermes" / "state.txt",
                  self.hermes / "workspace" / ".secret" / "a.txt"]
        hermes = [self.hermes / one for one in ("state.db", "config.yaml", "memories/MEMORY.md", "sessions/a.jsonl", "logs/agent.log", "cache/bws_cache.json",
                  "cache/web/a.txt", "quiet-mail/notes.txt", "quiet-mail-notes.txt", "profiles/work/cache/images/a.png", "skills/a.md")]
        keys = [self.docs / one for one in ("id_rsa", "id_ed25519.pub", "id_rsa.bak", "ID_RSA", "server.pem", "server.key", "prod.env", ".env.local", "a.env.txt", "state.db",
                "state.db-wal", "state.db.bak", "auth.json", "credentials.json", "credentials.json.old", "passwords.csv", "secrets.yaml", "my.kdbx", "my passwords.txt", "kubeconfig", "accessKeys.csv",
                "aws_access_keys.csv", "client_secret_4.json", "service-account.json", "recovery-codes.txt",
                "putty.ppk", "cert.p12", "token.txt", "login.keychain-db", "env", "shadow~", "blocked.txt", "held.txt", "asks.txt")]
        for path in hidden + hermes + keys:
            self.file(path)
        for path in outside + hidden + hermes + keys:
            self.not_taken(path)
        self.not_taken("~nobody/x", "whole path")
        self.not_taken("~", "whole path")
        self.not_taken("a\0b", "whole path")
        self.not_taken(f"{self.home}/a\nb", "whole path")
        self.not_taken(f"{self.home}/\ud800", "whole path")
        self.not_taken("/" + "a" * 5000, "whole path")
        self.not_taken(f"{self.home}/../other/a.txt")
        self.not_taken(self.work, "isn't a file")

    def test_what_is_not_taken_is_not_told_of(self):
        """The same words for one that is there and one that isn't."""
        there, gone = self.file(self.home / ".ssh" / "id_rsa"), self.home / ".ssh" / "id_dsa"
        self.assertEqual(self.not_taken(there).replace("id_rsa", ""), self.not_taken(gone).replace("id_dsa", ""))
        (self.home / "link").symlink_to(gone)
        self.assertIn("can't be attached", self.not_taken(self.home / "link"))

    def test_a_bot_of_its_own_takes_only_its_own(self):
        HOME[0] = self.hermes = self.home / ".hermes" / "profiles" / "work"
        self.assertEqual(self.taken(self.file(self.hermes / "cache" / "images" / "a.png")), "a.png")
        self.not_taken(self.file(self.home / ".hermes" / "cache" / "images" / "a.png"))

    def test_hermes_home_is_its_own_however_it_is_written(self):
        HOME[0] = self.hermes = self.home / "Bots"
        for name in ("Bots", "bots", "BOTS"):
            self.not_taken(self.file(self.home / name / "config.yaml"))
        # An accent can be a letter's own or one behind it, on the same disk.
        HOME[0] = self.hermes = WORK[0] = self.home / "Documents" / "Caf\u00e9"
        self.hermes.mkdir()
        for name in ("Caf\u00e9", "Cafe\u0301", "CAFE\u0301"):
            self.not_taken(self.file(self.docs / name / "config.yaml"))

    def test_a_working_folder_that_is_too_much_is_none(self):
        path = self.file(self.home.parent / "other" / "a.txt")
        for work in (self.home.parent, "/", "/etc", self.home / ".ssh"):
            WORK[0] = work
            self.not_taken(path)
            self.not_taken("/etc/hosts")
            self.not_taken(self.file(self.home / ".ssh" / "config"))
        WORK[0] = self.home
        self.not_taken(path)
        self.not_taken(self.file(self.home / ".ssh" / "config"))
        # Hermes' own image has its home for a home.
        PERSON[0], WORK[0] = self.hermes, self.hermes
        self.not_taken(self.file(self.hermes / "notes.txt"))
        self.assertEqual(self.taken(self.file(self.hermes / "workspace" / "a.txt")), "a.txt")

    def test_a_file_with_a_second_name_is_not_taken(self):
        secret = self.file(self.home / ".ssh" / "id_rsa")
        os.link(secret, self.docs / "notes.txt")
        self.not_taken(self.docs / "notes.txt", "second name")

    def test_what_is_no_file_is_not_taken_and_not_waited_for(self):
        os.mkfifo(self.docs / "pipe")
        (self.docs / "folder").mkdir()
        self.not_taken(self.docs / "pipe", "isn't a file")
        self.not_taken(self.docs / "folder", "isn't a file")
        locked = self.file(self.docs / "locked.txt")
        locked.chmod(0)
        if os.geteuid():
            self.not_taken(locked, "no file")

    def test_one_that_was_swapped_after_the_look_is_not_taken(self):
        """Whatever was put in its way, a link there ends it."""
        secret, path = self.file(self.home / ".ssh" / "id_rsa", b"secret"), self.file(self.docs / "notes.txt")
        opens = os.open

        def swapped(name, *more, **named):
            if name == path.name:
                path.unlink()
                path.symlink_to(secret)
            return opens(name, *more, **named)

        with mock.patch.object(os, "supports_dir_fd", {swapped}), mock.patch.object(os, "open", swapped):
            self.not_taken(path, "no file")
        path.unlink()
        folder = self.docs / "folder"
        self.file(folder / "id.txt")
        self.file(self.home / ".ssh" / "id.txt", b"secret")

        def moved(name, *more, **named):
            if name == "folder" and not folder.is_symlink():
                folder.rename(self.docs / "before")
                folder.symlink_to(self.home / ".ssh")
            return opens(name, *more, **named)

        with mock.patch.object(os, "supports_dir_fd", {moved}), mock.patch.object(os, "open", moved):
            self.not_taken(folder / "id.txt", "no file")

    def test_a_private_key_is_not_taken_whatever_it_is_called(self):
        for kind in ("", "RSA ", "OPENSSH ", "ENCRYPTED "):
            for before in ("x\n", "x" * 5_000_000):
                for spelled in ("utf-8", "utf-16", "utf-16-be"):
                    text = f"{before}-----BEGIN {kind}PRIVATE KEY-----\n".encode(spelled)
                    self.not_taken(self.file(self.docs / "notes.txt", text), "private key")
        self.assertEqual(self.taken(self.file(self.docs / "notes.txt", b"-----BEGIN PUBLIC KEY-----")), "notes.txt")

    def test_from_a_sandbox_only_what_was_sent_is_taken(self):
        """The same name is another file there, and never this computer's."""
        sent = self.file(self.hermes / "cache" / "documents" / "sent.pdf")
        here = [self.file(self.docs / "a.txt"), self.file(self.work / "b.txt"), self.file(self.hermes / "workspace" / "c.txt"), self.file(self.hermes / "cache" / "web" / "d")]
        for terminal in ("docker", "ssh", "modal"):
            TERMINAL[0] = terminal
            for path in (*here, "/root/.hermes/cache/web/d", "/root/.hermes/cache/documents/../../config.yaml", "/workspace/report.pdf", "~/a.txt"):
                self.assertIn("sandbox", self.not_taken(path))
            for path in (sent, "/root/.hermes/cache/documents/sent.pdf", "~/.hermes/cache/documents/sent.pdf"):
                draft = self.draft(attachments=[str(path)])
                self.assertEqual(self.read(draft)["attachments"][0]["name"], "sent.pdf")
                self.tool(draft_id=draft, attachments=[])
        TERMINAL[0] = "local"
        with mock.patch.dict(sys.modules, {"tools.file_tools_paths": None}):
            self.assertIn("sandbox", self.not_taken(here[0]))

    def test_a_files_name_is_shown_as_it_is(self):
        path = self.file(self.docs / "invoice\u202efdp.exe")
        self.assertEqual(self.taken(path), "invoicefdp.exe")

    def test_a_link_goes_by_its_files_own_name(self):
        home = self.docs
        (home / "payroll.xlsx").write_bytes(b"one")
        (home / "photo.jpg").symlink_to(home / "payroll.xlsx")
        self.assertEqual(self.read(self.draft(attachments=[str(home / "photo.jpg")]))["attachments"][0]["name"], "payroll.xlsx")

    def test_without_hermes_rule_no_file_is_taken(self):
        path = self.file(self.docs / "a.txt")
        with mock.patch.dict(sys.modules, {"agent.file_safety": None}):
            self.assertIn("none can be attached", self.tool(body="x", attachments=[str(path)])["error"])
        with mock.patch.object(_safety, "get_read_block_error", side_effect=RuntimeError):
            self.assertFalse(self.tool(body="x", attachments=[str(path)])["ok"])

    def test_files_over_the_limit_leave_nothing(self):
        path = self.docs / "large"
        path.write_bytes(b"123456")
        with mock.patch.object(plugin.drafts, "MOST_BYTES", 10):
            self.assertIn("MB", self.tool(body="x", attachments=[str(path), str(path)])["error"])
        self.assertEqual(self.copies(), [])

    def test_the_person_can_take_a_file_off(self):
        paths = []
        for name in ("a.txt", "b.txt"):
            paths.append(str(self.docs / name))
            Path(paths[-1]).write_text(name)
        draft = self.draft(attachments=paths)
        self.post(draft, "edit", revision=1, to=[], cc=[], bcc=[], subject="", body="", attachments=[1])
        self.assertEqual([one["name"] for one in self.read(draft)["attachments"]], ["b.txt"])
        self.assertEqual(len(self.copies()), 1)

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
        self.post(draft, "renew", device=PHONE, last=True)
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

    DAY = 24 * 60

    def gone(self, draft, words):
        answer = self.client.get(f"/drafts/{draft}", params={"session": "chat-1"})
        self.assertEqual(answer.status_code, 410)
        self.assertIn(words, answer.json()["detail"])

    def test_a_settled_drafts_files_go_in_a_day_and_its_text_in_a_week(self):
        path = str(self.file(self.docs / "a.txt"))
        sent, declined, waiting = (self.draft(attachments=[path], body="a secret") for _ in range(3))
        self.post(sent, "claim", revision=1, device=PHONE)
        self.post(sent, "renew", device=PHONE, last=True)
        self.post(sent, "outcome", device=PHONE, state="sent")
        self.post(declined, "outcome", device=PHONE, state="declined")
        self.assertEqual(len(self.copies()), 3)
        with self.later(1.1 * self.DAY):
            self.assertEqual(self.read(sent)["body"], "a secret")
            self.assertEqual([one.parent.name for one in self.copies()], [waiting])
            self.assertEqual(self.client.get(f"/drafts/{sent}/attachments/0", params={"session": "chat-1", "revision": 1}).status_code, 422)
            self.post(declined, "claim", 422, revision=1, device=PHONE)
            self.post(declined, "edit", revision=1, to=["mei@example.com"], cc=[], bcc=[], subject="", body="a secret", attachments=[])
            self.assertEqual(self.post(declined, "claim", revision=2, device=PHONE)["state"], "sending")
            self.post(declined, "outcome", device=PHONE, state="draft")
            self.post(declined, "outcome", device=PHONE, state="declined")
        with self.later(9 * self.DAY):
            self.assertEqual(self.read(waiting)["state"], "draft")
            self.gone(sent, "was sent")
            self.gone(declined, "never sent")
            answer = self.tool(draft_id=sent)
            self.assertEqual((answer["ok"], answer["state"]), (False, "sent"), "how it ended is still known")
            self.assertFalse(self.tool(draft_id=sent, body="x")["ok"])
            self.post(sent, "claim", 410, revision=1, device=PHONE)
            self.assertEqual([one["id"] for one in self.client.get("/drafts", params={"session": "chat-1"}).json()["drafts"]], [waiting])
        self.assertEqual((self.hermes / "quiet-mail" / "drafts.db").read_bytes().count(b"a secret"), 1, "overwritten, not only forgotten")
        with self.later(31 * self.DAY):
            self.gone(waiting, "never sent")
            self.assertEqual(self.copies(), [])
        with self.later(100 * self.DAY):
            self.gone(sent, "no draft with that id")

    def test_one_that_may_have_gone_is_kept_with_its_files(self):
        draft = self.draft(attachments=[str(self.file(self.docs / "a.txt"))])
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "renew", device=PHONE, last=True)
        with self.later(8 * self.DAY):
            self.assertEqual(self.read(draft)["state"], "uncertain")
            self.assertEqual(len(self.copies()), 1)
        with self.later(31 * self.DAY):
            self.gone(draft, "may have been sent")
            self.assertEqual(self.tool(draft_id=draft)["state"], "uncertain")

    def test_there_is_an_end_to_how_much_is_kept(self):
        with mock.patch.object(plugin.drafts, "MOST_WAITING", 2):
            first, _ = self.draft(), self.draft()
            self.assertIn("2 drafts of this chat", self.tool(body="x")["error"])
            self.assertTrue(self.tool(draft_id=first, body="x")["ok"], "one that is there can be changed")
            self.assertTrue(self.tool("chat-2", body="x")["ok"])
            self.post(first, "outcome", device=PHONE, state="declined")
            self.draft()
        with mock.patch.object(plugin.drafts, "MOST_DRAFTS", 4):
            self.assertIn("most that are kept", self.tool("chat-3", body="x")["error"])
        path = self.file(self.docs / "a.bin", b"1" * 200_000)
        with mock.patch.object(plugin.drafts, "MOST_KEPT", 300_000):
            draft = self.draft(attachments=[str(path)])
            self.assertIn("most that is kept", self.tool(body="x", attachments=[str(path)])["error"])
            self.assertIn("most that is kept", self.tool(draft_id=draft, attachments=[str(path)])["error"])
            self.assertEqual(len(self.copies()), 1)

    def test_side_tasks_count_with_their_chat(self):
        self.session("chat-1")
        self.session("chat-2")
        for one in range(6):
            self.session(f"task-{one}", parent="chat-1", delegate_from="chat-1")
        with mock.patch.object(plugin.drafts, "MOST_WAITING", 3):
            for one in range(3):
                self.assertTrue(self.tool(f"task-{one}", to=["mei@example.com"], body="x")["ok"])
            for session in ("task-3", "task-0", "chat-1"):
                self.assertIn("3 drafts of this chat", self.tool(session, body="x")["error"])
            self.assertTrue(self.tool("chat-2", body="x")["ok"], "another chat's has its own")
            with mock.patch.object(_SessionDB, "get_session", side_effect=RuntimeError):
                self.assertTrue(self.tool("chat-2", body="x")["ok"], "Hermes can't say, so a session stands for itself")
                self.assertTrue(self.tool("chat-2", body="x")["ok"])
                self.assertFalse(self.tool("chat-2", body="x")["ok"])

    def test_every_field_has_an_end(self):
        long = "x" * 1_000_000
        for args in ({"to": ["mei@example.com"] * 101}, {"to": [long + "@example.com"]}, {"subject": "x" * 501}, {"draft_id": long}, {"attachments": [long]},
                     {"attachments": ["~/a"] * 11}, {"to": ["@" * 300 + "<"]},
                     *({"body": "x", "reply": {**self.LETTER, **more}} for more in (
                         {"message_id": f"<{long}@b>"}, {"message_id": "<" + "@" * 1_000_000}))):
            began = time.perf_counter()
            self.assertFalse(self.tool(**args)["ok"], str(args)[:80])
            self.assertLess(time.perf_counter() - began, 1)
        kept = self.read(self.tool(body="x", to=["mei@example.com"], reply={**self.LETTER, "references": ["<a@b>"] * 1000, "from": long, "to": [long] * 1000, "cc": long,
                                                                           "subject": long, "date": long, "quote": long})["draft_id"])
        self.assertLess(len(json.dumps(kept)), 120_000)

    def test_a_number_past_its_end_is_an_answer(self):
        draft = self.draft(attachments=[str(self.file(self.docs / "a.txt"))])
        for query in ({"offset": 2 ** 70}, {"offset": 14_000_001}, {"revision": 2 ** 70}, {"length": 2 ** 70}):
            answer = self.client.get(f"/drafts/{draft}/attachments/0", params={"session": "chat-1", "revision": 1, **query})
            self.assertEqual(answer.status_code, 422, query)
        for index in (2 ** 70, -1, 10):
            self.assertEqual(self.client.get(f"/drafts/{draft}/attachments/{index}", params={"session": "chat-1", "revision": 1}).status_code, 422)
        self.post(draft, "claim", 422, revision=2 ** 70, device=PHONE)
        for chat in ("x" * 201, ["x"] * 51):
            self.assertEqual(self.client.get(f"/drafts/{draft}", params={"session": chat}).status_code, 422)

    def test_nobody_else_on_the_computer_can_read_them(self):
        folder = self.hermes / "quiet-mail"
        for one in (folder, folder / "files"):
            one.mkdir(mode=0o755)
            one.chmod(0o755)
        draft = self.draft(attachments=[str(self.file(self.docs / "a.txt"))])
        for one in (folder, *folder.rglob("*")):
            self.assertEqual(one.stat().st_mode & 0o077, 0, one)
        self.assertEqual(len(self.copies()), 1)
        folder.chmod(0o777)
        self.read(draft)
        self.assertEqual(folder.stat().st_mode & 0o777, 0o700)

    # A store that is in the way, damaged, or written to by another

    def db(self, *ask):
        with contextlib.closing(sqlite3.connect(self.hermes / "quiet-mail" / "drafts.db")) as db, db:
            return db.execute(*ask).fetchall()

    def test_a_store_in_use_is_said_so(self):
        draft = self.draft()
        connect = sqlite3.connect
        with contextlib.closing(connect(self.hermes / "quiet-mail" / "drafts.db", isolation_level=None)) as other:
            other.execute("BEGIN EXCLUSIVE")
            with mock.patch.object(sqlite3, "connect", lambda path, **more: connect(path, **{**more, "timeout": 0.05})):
                self.assertIn("in use", self.tool(draft_id=draft)["error"])
                self.assertEqual(self.client.get(f"/drafts/{draft}", params={"session": "chat-1"}).status_code, 503)
        self.assertEqual(self.read(draft)["state"], "draft", "nothing was set aside")

    def test_a_damaged_store_is_set_aside_and_a_new_one_begun(self):
        folder = self.hermes / "quiet-mail"
        for damage in (lambda path: path.write_bytes(b"not a store" * 500), lambda path: (path.unlink(), self.db("CREATE TABLE drafts (other TEXT)"))):
            draft = self.draft(attachments=[str(self.file(self.docs / "a.txt"))])
            damage(folder / "drafts.db")
            with self.assertLogs(plugin.drafts.logger, "ERROR"):
                later = self.draft()
            self.assertEqual(self.read(later)["state"], "draft")
            self.gone(draft, "set aside")
            self.assertEqual(self.copies(), [])
            aside = max(folder.glob("damaged-*"), key=lambda one: one.stat().st_mtime)
            self.assertEqual(aside.stat().st_mode & 0o077, 0)
            self.assertTrue((aside / "drafts.db").exists() and list(aside.glob("files/*/*")))
        with self.later(200 * self.DAY):
            self.draft()
            self.assertEqual([*folder.glob("damaged-*")], [])

    def test_a_store_another_process_began_anew_stays(self):
        draft = self.draft()
        plugin.drafts._set_aside(4)
        self.assertEqual(self.read(draft)["state"], "draft")

    def test_processes_that_find_it_damaged_at_once_share_the_new_one(self):
        """All of them keep their draft, and one store is set aside."""
        folder = self.hermes / "quiet-mail"
        program = (
            "import sys, types, importlib.util, pathlib, time\n"
            f"sys.modules['hermes_constants'] = types.SimpleNamespace(get_hermes_home=lambda: {str(self.hermes)!r})\n"
            f"spec = importlib.util.spec_from_file_location('drafts', {str(ROOT / 'drafts.py')!r})\n"
            "drafts = importlib.util.module_from_spec(spec)\n"
            "spec.loader.exec_module(drafts)\n"
            "print(flush=True)\n"
            "sys.stdin.readline()\n"
            "for _ in range(5):\n"
            "    print(drafts.save({'to': ['mei@example.com'], 'body': 'x'}, 'chat-1', None)['id'], flush=True)\n")
        for _ in range(4):
            folder.mkdir(exist_ok=True)
            (folder / "drafts.db").write_bytes(b"not a store" * 500)
            runs = [subprocess.Popen([sys.executable, "-B", "-c", program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) for _ in range(4)]
            for run in runs:
                run.stdout.readline()
            for run in runs:
                run.stdin.write("\n")
                run.stdin.flush()
            told = [run.communicate(timeout=60) for run in runs]
            made = [one for out, _ in told for one in out.split()]
            self.assertEqual(len(made), 20, told)
            self.assertEqual({one for (one,) in self.db("SELECT id FROM drafts")}, set(made))
            self.assertEqual(len([*folder.glob("damaged-*")]), 1)
            shutil.rmtree(folder)

    def test_a_link_that_looks_like_one_set_aside_is_left_alone(self):
        self.draft()
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        os.utime(elsewhere, (0, 0))
        for name, to in (("damaged-1", self.home / "nowhere"), ("damaged-2", elsewhere)):
            (self.hermes / "quiet-mail" / name).symlink_to(to)
        (self.hermes / "quiet-mail" / "damaged-3").write_text("x")
        self.assertEqual(self.client.get("/drafts/draft-00000000000000000000", params={"session": "chat-1"}).json()["detail"], "There is no draft with that id.")
        with self.later(200 * self.DAY):
            self.draft()
        self.assertTrue(elsewhere.exists())

    def test_the_drafts_of_version_0_1_are_brought_over(self):
        draft = self.draft(body="Kept.", attachments=[str(self.file(self.docs / "a.txt"))])
        others = [self.draft() for _ in range(3)]
        self.post(others[0], "outcome", device=PHONE, state="declined")
        self.post(others[1], "claim", revision=1, device=PHONE)
        self.post(others[1], "renew", device=PHONE, last=True)
        rows = self.db("SELECT id, session, updated, draft FROM drafts")
        for name in ("DROP TABLE drafts", "CREATE TABLE drafts (id TEXT PRIMARY KEY, session TEXT, updated REAL, draft TEXT)"):
            self.db(name)
        for one, session, updated, text in rows:
            old = {key: value for key, value in json.loads(text).items() if key != "hidden"}
            self.db("INSERT INTO drafts VALUES (?, ?, ?, ?)", (one, session, updated, "{" if one == others[2] else json.dumps(old)))
        kept = self.read(draft)
        self.assertEqual((kept["body"], kept["state"], kept["hidden"], kept["attachments"][0]["name"]), ("Kept.", "draft", 0, "a.txt"))
        part = self.client.get(f"/drafts/{draft}/attachments/0", params={"session": "chat-1", "revision": 1})
        self.assertEqual(base64.b64decode(part.json()["data"]), b"one")
        self.assertEqual(self.read(others[0])["state"], "declined")
        self.assertEqual(self.post(others[1], "outcome", device=PHONE, state="sent")["state"], "sent")
        self.gone(others[2], "damaged")
        self.assertEqual([*(self.hermes / "quiet-mail").glob("damaged-*")], [])
        self.assertEqual(self.tool(draft_id=draft, subject="Saturday")["revision"], 2)

    def test_damage_that_shows_later_is_said_and_then_over(self):
        for _ in range(30):
            self.draft(body="x" * 5000)
        path = self.hermes / "quiet-mail" / "drafts.db"
        data = bytearray(path.read_bytes())
        data[8192:] = b"\xff" * (len(data) - 8192)
        path.write_bytes(data)
        answers = [self.tool(to=["mei@example.com"], body="x") for _ in range(2)]
        self.assertTrue(answers[1]["ok"], answers)
        self.assertTrue(answers[0]["ok"] or "set aside" in answers[0]["error"])

    def test_what_another_program_wrote_into_a_draft_is_not_believed(self):
        (self.hermes / "auth.json").write_text("secret")
        draft = self.draft(attachments=[str(self.file(self.docs / "a.txt"))])
        whole = json.loads(self.db("SELECT draft FROM drafts")[0][0])
        file = whole["attachments"][0]
        route = f"/drafts/{draft}/attachments/0"
        for change in ({"attachments": [{**file, "key": "../../../auth.json"}]}, {"attachments": [{**file, "key": 4}]}, {"attachments": [{}]}, {"state": "gone"},
                       {"heard": []}, {"handed": None}, {"to": "x"}, {"id": "draft-00000000000000000000"}, {"revision": "1"}):
            self.db("UPDATE drafts SET draft = ?", (json.dumps({**whole, **change}),))
            answer = self.client.get(route, params={"session": "chat-1", "revision": 1})
            self.assertEqual(answer.status_code, 410, change)
            self.assertFalse(self.tool(draft_id=draft)["ok"])
            self.assertEqual(self.client.get("/drafts", params={"session": "chat-1"}).json(), {"drafts": []})
            self.post(draft, "outcome", 410, device=PHONE, state="declined")
        for text in ("{", "[]", "null", "[" * 100_000, "4"):
            self.db("UPDATE drafts SET draft = ?", (text,))
            self.gone(draft, "damaged")
        for key in ("../../../auth.json", "", "A" * 16, None, 4):
            with self.assertRaises(plugin.drafts.Refused):
                plugin.drafts._copy(draft, key)
        # And a link in the place of a copy.
        self.db("UPDATE drafts SET draft = ?", (json.dumps(whole),))
        copy = self.copies()[0]
        copy.unlink()
        copy.symlink_to(self.hermes / "auth.json")
        answer = self.client.get(route, params={"session": "chat-1", "revision": 1})
        self.assertEqual((answer.status_code, "c2Vj" in answer.text), (422, False))

    def test_whatever_goes_wrong_is_an_answer(self):
        draft = self.draft()
        for error in (RuntimeError("x"), MemoryError(), PermissionError(13, "No"), RecursionError(), sqlite3.ProgrammingError("x")):
            with mock.patch.object(plugin.drafts, "_open", side_effect=error), mock.patch.object(api.drafts, "_open", side_effect=error), self.assertLogs():
                self.assertFalse(self.tool(draft_id=draft)["ok"])
                self.assertIn(self.client.get(f"/drafts/{draft}", params={"session": "chat-1"}).status_code, (500, 503))
        with self.assertLogs():
            self.assertFalse(json.loads(plugin.handle("nothing"))["ok"])
        for args in ({"to": [4]}, {"to": {}}, {"subject": []}, {"body": {}}, {"reply": "x"}, {"reply": [1]}, {"reply": {**self.LETTER, "message_id": 4}},
                     {"attachments": {}}, {"attachments": [None]}, {"draft_id": 4}, {"draft_id": ["x"]}):
            self.assertFalse(self.tool(**args)["ok"], args)
        answer = self.tool(body="a\ud800b", to=["mei@example.com"])
        self.assertEqual(self.read(answer["draft_id"])["body"], "ab")

    # Names, and what doesn't show

    def test_a_name_that_is_another_address_is_not_taken(self):
        for one in ("mei@example.com <x@other.example>", '"mei@example.com" <x@other.example>', "paypal.com <x@other.example>", "ＰayPal.com support <x@other.example>"):
            self.assertIn("another address", self.tool(to=[one], body="x")["error"], one)
        fine = ["mei@example.com <mei@example.com>", "J. Smith <j@example.com>", "Mei Lin, Ph.D. <m@example.com>".replace(",", ""), "example.com <info@mail.example.com>",
                "mei.lin <mei.lin@example.com>"]
        self.assertEqual(self.read(self.draft(to=fine))["to"], fine)
        # The person was warned of theirs, and an email's own writer goes by the address.
        draft = self.draft()
        odd = "mei@example.com <x@other.example>"
        self.assertEqual(self.post(draft, "edit", revision=1, to=[odd], cc=[], bcc=[], subject="", body="", attachments=[])["to"], [odd])
        kept = self.read(self.tool(body="x", reply={**self.LETTER, "from": odd})["draft_id"])
        self.assertEqual((kept["to"], kept["reply"]["from"]), (["x@other.example"], odd))

    def test_what_doesnt_show_isnt_kept(self):
        for one in ("M\u202eei <mei@example.com>", "Mei\u200b <mei@example.com>", "me\u200bi@example.com", "mei\u200f@example.com", "Mei\u2028 <mei@example.com>",
                    "Mei\x00 <mei@example.com>", "\u3164 <mei@example.com>", "Mei\ufeff <mei@example.com>", "Mei\ufe0f <mei@example.com>", "mei\ufe0f@example.com"):
            self.assertFalse(self.tool(to=[one], body="x")["ok"], ascii(one))
        kept = self.read(self.draft(subject="a\u202eb\x00\u200bc", body="a\x00b\u202ec\r\nd\u2028e\U000e0041f\u2066"))
        self.assertEqual((kept["subject"], kept["body"]), ("abc", "abc\nd\nef"))
        self.assertIn("one line", self.tool(subject="a\u2028b", body="x")["error"])
        kept = self.read(self.tool(body="x", to=["mei@example.com"], reply={**self.LETTER, "from": "M\u202eei\x00 <mei@example.com>", "quote": "a\u200bb"})["draft_id"])
        self.assertEqual((kept["reply"]["from"], kept["reply"]["quote"]), ("Mei <mei@example.com>", "ab"))

    def test_the_app_and_this_take_out_the_same(self):
        for one in json.loads((ROOT / "tests" / "visible.json").read_text()):
            self.assertEqual(plugin.drafts.visible(one["in"]), (one["out"], one["hidden"]), one["why"])
            self.assertEqual(plugin.drafts.visible(one["out"]), (one["out"], 0), one["why"])

    def test_how_much_was_hidden_is_told(self):
        secret = "".join(chr(0xFE00 + one % 16) for one in range(1607))
        draft = self.draft(subject="Fri\u200bday", body="Thanks" + secret, attachments=[str(self.file(self.docs / "pl\u200ban.txt"))])
        kept = self.read(draft)
        self.assertEqual((kept["subject"], kept["body"], kept["attachments"][0]["name"], kept["hidden"]), ("Friday", "Thanks", "plan.txt", 1609))
        self.assertEqual(self.tool(draft_id=draft, body="Thanks.")["revision"], 2)
        self.assertEqual(self.read(draft)["hidden"], 2, "what is still there of it")
        # What the person typed is theirs.
        self.post(draft, "edit", revision=2, to=["mei@example.com"], cc=[], bcc=[], subject="Fri\u200bday", body="x", attachments=[])
        kept = self.read(draft)
        self.assertEqual((kept["subject"], kept["hidden"]), ("Friday", 0))

    def test_cleaning_takes_no_time(self):
        for text in ("\u05e9 " * 100_000, "\u200c" * 200_000, " \u200f" * 100_000, "a \n" * 66_000, "\u0634\u200c\u200d" * 66_000):
            began = time.perf_counter()
            plugin.drafts.visible(text)
            self.assertLess(time.perf_counter() - began, 3)

    def test_what_languages_and_emoji_need_stays(self):
        text = "\u200fשלום\u200e 2\tمی\u200cخواهم 👩\u200d👩\u200d👧 \U0001f3f4\U000e0067\U000e0062\U000e0065\U000e006e\U000e0067\U000e007f ❤️ 🫩"
        draft = self.draft(body=text, to=["\u200fדנה\u200f <d@example.com>"])
        self.assertEqual((self.read(draft)["body"], self.read(draft)["to"]), (text, ["\u200fדנה\u200f <d@example.com>"]))

    def test_only_who_had_the_turn_can_say_that_it_was_sent(self):
        draft = self.draft()
        self.post(draft, "outcome", 409, device=PHONE, state="sent")
        self.assertEqual(self.post(draft, "outcome", device=PHONE, state="draft")["state"], "draft", "one whose claim never came through")
        self.post(draft, "outcome", device=PHONE, state="declined")
        self.post(draft, "outcome", 409, device=PHONE, state="sent")
        self.post(draft, "claim", revision=1, device=PHONE)
        self.post(draft, "outcome", 409, device=MAC, state="sent")
        self.post(draft, "outcome", device=PHONE, state="draft")
        self.post(draft, "outcome", 409, device=PHONE, state="sent")
        self.post(draft, "claim", revision=1, device=PHONE)
        with self.later(11):
            self.post(draft, "outcome", 409, device=PHONE, state="sent")
            self.assertEqual(self.read(draft)["state"], "draft")
        self.assertIn("last line", self.client.post(f"/drafts/{draft}/outcome", params={"session": "chat-1"}, json={"device": PHONE, "state": "sent"}).json()["detail"])
        self.post(draft, "renew", device=PHONE, last=False)
        self.post(draft, "outcome", 409, device=PHONE, state="sent")
        self.post(draft, "renew", device=PHONE, last=True)
        self.assertEqual(self.post(draft, "outcome", device=PHONE, state="sent")["state"], "sent")
        self.assertEqual(self.post(draft, "outcome", device=PHONE, state="sent")["state"], "sent", "a report that is made again")

    def test_hermes_is_asked_whose_a_draft_is_with_the_store_free(self):
        self.session("chat-1")
        self.session("chat-2")
        draft = self.draft()
        connect = sqlite3.connect

        def is_free(session):
            with contextlib.closing(connect(self.hermes / "quiet-mail" / "drafts.db", timeout=0, isolation_level=None)) as db:
                db.execute("BEGIN EXCLUSIVE")
            return _SessionDB.rows.get(session)

        with mock.patch.object(_SessionDB, "get_session", side_effect=is_free) as asked:
            self.assertEqual(self.client.get(f"/drafts/{draft}", params={"session": "chat-2"}).status_code, 403)
            self.post(draft, "claim", 403, chat="chat-2", revision=1, device=MAC)
            self.assertEqual(self.client.get("/drafts", params={"session": "chat-2"}).json(), {"drafts": []})
            self.assertTrue(asked.called)

    def test_nothing_here_can_send(self):
        routes = {(method, route.path) for route in api.router.routes for method in route.methods}
        self.assertEqual({path for method, path in routes if method == "POST"},
                         {f"/drafts/{{draft_id}}/{what}" for what in ("edit", "claim", "renew", "outcome")})
        for file in ("__init__.py", "drafts.py", "files.py", "himalaya.py", "dashboard/plugin_api.py"):
            text = (ROOT / file).read_text().replace("get_subprocess_home", "")
            for word in ("smtplib", "imaplib", "urllib", "socket", "subprocess", "requests"):
                self.assertNotIn(word, text)


if __name__ == "__main__":
    unittest.main()
