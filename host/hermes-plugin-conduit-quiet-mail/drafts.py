"""Email drafts, kept until the person decides.

There is no way to send from here: no password, no mail server, no route for
it. The Conduit Quiet app reads a draft, shows all of it, and sends what it
showed itself. What this keeps straight is which version is the latest, and
that one device at a time sends it.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import secrets
import shutil
import sqlite3
import time
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Iterator

from hermes_constants import get_hermes_home

TEXTS = ("subject", "body")
PEOPLE = ("to", "cc", "bcc")
DRAFT_ID = re.compile(r"draft-[0-9a-f]{20}")
_PLAIN = r"[^\s@<>,;\"]+@[^\s@<>,;\"]+\.[^\s@<>,;\"]+"
# A quote inside a name is a letter of it, as in the Hebrew for Ltd or Dr.
ADDRESS = re.compile(rf'(?:"(?:[^"\\]|\\.)*"|[^<>,;]*)\s*<{_PLAIN}>|{_PLAIN}')
MESSAGE_ID = re.compile(r"<[!-;=?-~]+@[!-;=?-~]+>")
MOST_PEOPLE = 100
MOST_BODY = 200_000
MOST_SUBJECT = 500
MOST_FILES = 10
MOST_QUOTE = 20_000
_ANSWERS = re.compile(r"(re|aw|sv|antw|השב|תגובה)\s*:", re.IGNORECASE)
# iCloud takes 20 MB a message, and files grow by a third on the way.
MOST_BYTES = 14_000_000
# A device that sends says so every half minute, and none of its waits on a
# mail server is longer than three. One silent for this long has stopped.
STALE = 10 * 60
KEPT = 90 * 24 * 3600


class Refused(ValueError):
    """What is wrong, in words for whoever asked."""


class Conflict(Refused):
    """The draft isn't what the app thought it was."""


class Elsewhere(Refused):
    """The draft is another chat's."""

    def __init__(self, state: str) -> None:
        super().__init__("That draft belongs to another chat. It can be read, changed and sent only there.")
        self.state = state


class Unsure(Refused):
    """Hermes can't say right now which chat is which."""


def _folder() -> Path:
    folder = Path(get_hermes_home()) / "quiet-mail"
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    return folder


@contextmanager
def _store() -> Iterator[sqlite3.Connection]:
    """One change at a time, whichever process makes it."""
    path = _folder() / "drafts.db"
    db = sqlite3.connect(path, timeout=10, isolation_level=None)
    try:
        db.execute("CREATE TABLE IF NOT EXISTS drafts (id TEXT PRIMARY KEY, session TEXT, updated REAL, draft TEXT)")
        os.chmod(path, 0o600)
        db.execute("BEGIN IMMEDIATE")
        try:
            yield db
            db.execute("COMMIT")
        except BaseException:
            db.execute("ROLLBACK")
            raise
    finally:
        db.close()


class _Chat:
    """The chat someone asks from, by any of its sessions' ids, and whether a
    draft is its own.

    A chat goes on under a new session when Hermes compacts it, and a side
    task (a delegated agent) has a session of its own that works for its
    chat's. Hermes keeps both links. A branch and a chat begun anew point back
    as well, and are chats of their own.
    """

    def __init__(self, sessions: list[str]) -> None:
        self._sessions = [one for one in sessions if one]
        self._known: dict[str, tuple[str, str]] = {}
        self._tops: set[tuple[str, str]] | None = None

    def has(self, owner: str) -> str | None:
        """Where the draft of session ``owner`` was begun: "" for this very
        chat, "task" and "chat" for a side task's seen from its chat and the
        other way round, "unknown" when nobody noted it, None for elsewhere."""
        if owner in self._sessions or not owner and not self._sessions:
            return ""
        if not owner:
            return "unknown"
        if not self._sessions:
            return None
        if self._tops is None:
            self._find(self._sessions)
            self._tops = {self._known[one] for one in self._sessions}
        self._find([owner])
        first, top = self._known[owner]
        if (first, top) in self._tops:
            return ""
        if any(top == one for _, one in self._tops):
            return "chat" if first == top else "task"
        return None

    def _find(self, sessions: list[str]) -> None:
        """For each, the session its chat began with, and the one that the
        chat it works for did."""
        sessions = [one for one in sessions if one not in self._known]
        path = Path(get_hermes_home()) / "state.db"
        if not sessions:
            return
        if not path.exists():
            self._known.update({one: (one, one) for one in sessions})
            return
        try:
            from hermes_state import SessionDB
            state = SessionDB(path, read_only=True)
            try:
                for one in sessions:
                    self._known[one] = _beginning(state, one)
            finally:
                state.close()
        except Exception as error:  # noqa: BLE001 - whatever went wrong, it isn't known
            raise Unsure("Hermes can't say right now which chat this draft belongs to. Try again in a moment.") from error


def _beginning(state: Any, session: str) -> tuple[str, str]:
    first, current, seen = None, session, {session}
    while row := state.get_session(current):
        parent = row.get("parent_session_id")
        if not parent or parent in seen or row.get("source") == "tool":
            break
        config = row.get("model_config") or {}
        try:
            config = json.loads(config) if isinstance(config, str) else config
        except ValueError:
            config = {}
        if config.get("_delegate_from") == parent:
            first = first or current
        elif parent in (config.get("_branched_from"), config.get("_reset_from")):
            break
        elif (state.get_session(parent) or {}).get("end_reason") != "compression":
            break
        seen.add(parent)
        current = parent
    return first or current, current


def _read(db: sqlite3.Connection, draft_id: str, sessions: list[str]) -> dict[str, Any]:
    row = None
    if isinstance(draft_id, str) and DRAFT_ID.fullmatch(draft_id):
        row = db.execute("SELECT draft, session FROM drafts WHERE id = ?", (draft_id,)).fetchone()
    if row is None:
        raise Refused("There is no draft with that id.")
    draft = _now(row[0])
    draft["begun"] = _Chat(sessions).has(row[1])
    if draft["begun"] is None:
        raise Elsewhere(draft["state"])
    return draft


def _agents(db: sqlite3.Connection, draft_id: str, session: str | None) -> dict[str, Any]:
    """For the agent, who has to be in the chat itself. One that nobody noted
    the chat of is the person's: its card still shows it."""
    draft = _read(db, draft_id, [session or ""])
    if draft["begun"] == "unknown":
        raise Elsewhere(draft["state"])
    return draft


def _now(text: str) -> dict[str, Any]:
    draft = json.loads(text)
    if draft["state"] == "sending" and _silence(draft) > STALE:
        draft["state"] = _unsent(draft)
    return draft


def _silence(draft: dict[str, Any]) -> float:
    """How long its sender has said nothing. By both clocks, so one that was
    set, or a computer that slept, takes nobody's turn; after a restart only
    the first is left."""
    wall, steady = time.time() - draft["heard"][0], time.monotonic() - draft["heard"][1]
    return wall if steady < 0 else min(wall, steady)


def _unsent(draft: dict[str, Any]) -> str:
    """What a draft is whose sender is out: nobody knows, if anyone was let
    at the last line of it and hasn't said that it didn't go."""
    return "uncertain" if draft["handed"] else "draft"


def _write(db: sqlite3.Connection, draft: dict[str, Any], session: str | None = None) -> None:
    now = time.time()
    db.execute(
        "INSERT INTO drafts VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET updated = excluded.updated, draft = excluded.draft",
        (draft["id"], session or "", now, json.dumps({key: value for key, value in draft.items() if key != "begun"}, ensure_ascii=False)),
    )
    for (old,) in db.execute("SELECT id FROM drafts WHERE updated < ?", (now - KEPT,)).fetchall():
        db.execute("DELETE FROM drafts WHERE id = ?", (old,))
        shutil.rmtree(_folder() / "files" / old, ignore_errors=True)


def _clean(given: dict[str, Any]) -> dict[str, Any]:
    """The fields that were given, checked. The app checks again, harder."""
    found: dict[str, Any] = {}
    for key in PEOPLE:
        if given.get(key) is None:
            continue
        people = [given[key]] if isinstance(given[key], str) else given[key]
        if not isinstance(people, list) or not all(isinstance(one, str) for one in people):
            raise Refused(f"{key} is a list of addresses.")
        people = [one.strip() for one in people if one.strip()]
        for one in people:
            if re.search(r"[\x00-\x1f\x7f]", one) or len(one) > 400 or not ADDRESS.fullmatch(one):
                raise Refused(f"{key}: {one!r} isn't one email address. Write each as name@example.com or Name <name@example.com>.")
        if len(people) > MOST_PEOPLE:
            raise Refused(f"{key} takes {MOST_PEOPLE} addresses at most.")
        found[key] = people
    for key, most in zip(TEXTS, (MOST_SUBJECT, MOST_BODY)):
        if given.get(key) is None:
            continue
        text = given[key]
        if not isinstance(text, str) or len(text) > most:
            raise Refused(f"{key} is text of {most} characters at most.")
        if key == "subject" and re.search(r"[\r\n]", text):
            raise Refused("The subject is one line.")
        found[key] = text
    if given.get("reply") is not None:
        found["reply"] = _reply(given["reply"])
    return found


def _one_line(value: Any, most: int = 400) -> str:
    return re.sub(r"[\x00-\x20\x7f]+", " ", value).strip()[:most] if isinstance(value, str) else ""


def _reply(given: Any) -> dict[str, Any] | None:
    """The email this one answers, as the agent read it. It is shown beside
    the draft and threads it, and is taken for nothing more."""
    if not given:
        return None
    if not isinstance(given, dict):
        raise Refused("reply is what you read of the email you answer: message_id, from, subject and the rest.")
    message_id = str(given.get("message_id") or "").strip()
    if not MESSAGE_ID.fullmatch(message_id) or len(message_id) > 300:
        raise Refused("reply.message_id is the one Message-ID header of the email you answer, with its < and >.")
    chain = given.get("references") or []
    chain = chain.split() if isinstance(chain, str) else chain
    if not isinstance(chain, list) or not all(isinstance(one, str) and MESSAGE_ID.fullmatch(one.strip()) for one in chain):
        raise Refused("reply.references is that email's References header: Message-IDs, each with its < and >.")
    if not isinstance(given.get("all"), bool):
        raise Refused("Say in reply.all whether this goes to everyone on that email (true) or only to who wrote it (false).")
    people = {}
    for key in ("to", "cc"):
        some = given.get(key) or []
        people[key] = [_one_line(one) for one in ([some] if isinstance(some, str) else some if isinstance(some, list) else [])][:MOST_PEOPLE]
    quote = given.get("quote")
    return {
        "message_id": message_id, "references": [one.strip() for one in chain][-20:], "all": given["all"],
        "from": _one_line(given.get("from")), "reply_to": _one_line(given.get("reply_to")), **people,
        "subject": _one_line(given.get("subject"), MOST_SUBJECT), "date": _one_line(given.get("date"), 100),
        "quote": quote[:MOST_QUOTE] if isinstance(quote, str) else "",
    }


def _answer_headers(draft: dict[str, Any], fields: dict[str, Any]) -> None:
    """What a reply takes from the email it answers when the agent leaves it
    out: who wrote it, and its subject."""
    reply = fields.get("reply")
    if not reply:
        return
    if not reply["all"] and "to" not in fields and not draft["to"]:
        fields.update(_clean({"to": [reply["reply_to"] or reply["from"]]}))
    if "subject" not in fields and not draft["subject"] and reply["subject"]:
        fields["subject"] = reply["subject"] if _ANSWERS.match(reply["subject"]) else f"Re: {reply['subject']}"


def _file(text: str) -> Path:
    """The file itself, where the links to it end: what Hermes' own tools may
    not read isn't taken, and it goes by its real name."""
    path = Path(text).expanduser()
    if not path.is_absolute() or not path.is_file():
        raise Refused(f"{text!r} isn't a file. Give its whole path.")
    path = path.resolve(strict=True)
    try:
        from agent.file_safety import get_read_block_error
        blocked = get_read_block_error(str(path))
    except Exception as error:  # noqa: BLE001 - whatever went wrong, it wasn't checked
        raise Refused("This Hermes can't say which files may be read, so none can be attached.") from error
    if blocked:
        raise Refused(f"{text!r} can't be attached: it holds passwords or keys, or is Hermes' own.")
    return path


def _take_files(draft_id: str, paths: Any) -> list[dict[str, Any]]:
    """Copies, so what the person looked at is what goes, whatever happens to
    the original."""
    paths = [paths] if isinstance(paths, str) else paths
    if not isinstance(paths, list) or not all(isinstance(one, str) for one in paths):
        raise Refused("attachments is a list of paths to files on this computer.")
    if len(paths) > MOST_FILES:
        raise Refused(f"{MOST_FILES} files at most.")
    folder = _folder() / "files" / draft_id
    files: list[dict[str, Any]] = []
    total = 0
    try:
        for one in paths:
            path = _file(one)
            # Not a link put in its place since it was looked at.
            with os.fdopen(os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)), "rb") as file:
                data = file.read(MOST_BYTES + 1)
            total += len(data)
            if total > MOST_BYTES:
                raise Refused(f"The files are over {MOST_BYTES // 1_000_000} MB together, more than an email takes.")
            folder.mkdir(parents=True, exist_ok=True, mode=0o700)
            key = secrets.token_hex(8)
            (folder / key).write_bytes(data)
            os.chmod(folder / key, 0o600)
            files.append({"key": key, "name": path.name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()})
    except OSError as error:
        _drop_files(draft_id, files)
        raise Refused(f"A file couldn't be read: {error.strerror}.") from error
    except Refused:
        _drop_files(draft_id, files)
        raise
    return files


def _drop_files(draft_id: str, files: list[dict[str, Any]]) -> None:
    for file in files:
        (_folder() / "files" / draft_id / file["key"]).unlink(missing_ok=True)


def _set_state(draft: dict[str, Any], state: str, device: str | None = None) -> None:
    draft.update(state=state, since=time.time(), claimed_by=device)
    _hear(draft)


def _hear(draft: dict[str, Any]) -> None:
    draft["heard"] = [time.time(), time.monotonic()]


def save(given: dict[str, Any], session: str | None) -> dict[str, Any]:
    """The agent's: a new draft, or changes to one nobody sent."""
    fields = _clean(given)
    draft_id = given.get("draft_id") or None
    with _store() as db:
        if draft_id:
            draft = _agents(db, draft_id, session)
            if draft["state"] in ("sending", "sent", "uncertain"):
                raise Refused({
                    "sending": "The person is sending this draft right now, so it can't be changed.",
                    "sent": "This draft was sent, so it can't be changed. Make a new one for another email.",
                    "uncertain": "This draft may have been sent, so it can't be changed. Ask the person before you draft it again.",
                }[draft["state"]])
        else:
            draft = {"id": "draft-" + secrets.token_hex(10), "revision": 0, "to": [], "cc": [], "bcc": [], "subject": "", "body": "",
                     "reply": None, "attachments": [], "handed": []}
        _answer_headers(draft, fields)
        before = draft["attachments"]
        if given.get("attachments") is not None:
            draft["attachments"] = _take_files(draft["id"], given["attachments"])
        draft.update(fields)
        draft["revision"] += 1
        draft["edited_by_person"] = False
        _set_state(draft, "draft")
        _write(db, draft, session)
        if draft["attachments"] is not before:
            _drop_files(draft["id"], before)
    return draft


def look(draft_id: str, session: str | None) -> dict[str, Any]:
    """The agent's: how one stands."""
    with _store() as db:
        return _agents(db, draft_id, session)


def get(draft_id: str, sessions: list[str]) -> dict[str, Any]:
    with _store() as db:
        return _read(db, draft_id, sessions)


def of_chat(sessions: list[str]) -> list[dict[str, Any]]:
    """A chat's own drafts, the newest first."""
    chat = _Chat(sessions)
    with _store() as db:
        rows = db.execute("SELECT draft, session FROM drafts ORDER BY rowid DESC").fetchall()
        return [{**_now(text), "begun": ""} for text, owner in rows if chat.has(owner) == ""][:50]


def _expect(draft: dict[str, Any], revision: int) -> None:
    if draft["revision"] != revision:
        raise Conflict("The draft was changed.")


def edit(draft_id: str, sessions: list[str], revision: int, given: dict[str, Any], keeps: list[int]) -> dict[str, Any]:
    """The person's own version, from the app. Files can only be taken off."""
    fields = _clean(given)
    with _store() as db:
        draft = _read(db, draft_id, sessions)
        _expect(draft, revision)
        if draft["state"] not in ("draft", "declined"):
            raise Conflict("The draft can't be changed now.")
        files = draft["attachments"]
        draft["attachments"] = [file for index, file in enumerate(files) if index in keeps]
        draft.update(fields)
        draft["revision"] += 1
        draft["edited_by_person"] = True
        _set_state(draft, "draft")
        _write(db, draft)
        _drop_files(draft_id, [file for index, file in enumerate(files) if index not in keeps])
    return draft


def claim(draft_id: str, sessions: list[str], revision: int, device: str, again: bool) -> dict[str, Any]:
    """One device's turn to send this very version."""
    with _store() as db:
        draft = _read(db, draft_id, sessions)
        _expect(draft, revision)
        state = draft["state"]
        # Its first claim's answer was lost. Past its last line it asks the person.
        mine = state == "sending" and draft["claimed_by"] == device and device not in draft["handed"]
        if not (state in ("draft", "declined") or mine or (again and state == "uncertain")):
            raise Conflict("The draft was sent, or is being sent from another device.")
        _set_state(draft, "sending", device)
        _write(db, draft)
    return draft


def renew(draft_id: str, sessions: list[str], device: str, last: bool) -> dict[str, Any]:
    """The device is still at it. With ``last`` it asks to send the last
    line, before which nothing was sent: only a yes from here lets it, and
    from then on nobody else is told that it didn't go."""
    with _store() as db:
        draft = _read(db, draft_id, sessions)
        if draft["state"] != "sending" or draft["claimed_by"] != device:
            raise Conflict("The turn to send it is over.")
        if last and device not in draft["handed"]:
            draft["handed"].append(device)
        _hear(draft)
        _write(db, draft)
    return draft


def settle(draft_id: str, sessions: list[str], state: str, device: str) -> dict[str, Any]:
    """How it ended, from the device that had its turn. ``draft`` gives the
    turn back: nothing was sent, by this try."""
    with _store() as db:
        draft = _read(db, draft_id, sessions)
        now = draft["state"]
        if state == "declined":
            if now not in ("draft", "declined"):
                raise Conflict("The draft isn't waiting any more.")
        elif now == "sent" and state != "sent":
            raise Conflict("The draft was sent.")
        elif now in ("draft", "declined") and state != "sent":
            return draft
        elif state == "sent" and (now != "sending" or device in draft["handed"]):
            pass  # It went, whoever has the turn by now: that one is stopped before its last line.
        elif draft["claimed_by"] != device:
            raise Conflict("The draft is another device's.")
        elif state == "draft":
            draft["handed"] = [one for one in draft["handed"] if one != device]
            state = _unsent(draft)
        if now != state:
            _set_state(draft, state, None if state in ("draft", "declined") else device)
        _write(db, draft)
    return draft


def read_file(draft_id: str, sessions: list[str], index: int, revision: int, offset: int, length: int) -> bytes:
    with _store() as db:
        draft = _read(db, draft_id, sessions)
        _expect(draft, revision)
        if not 0 <= index < len(draft["attachments"]):
            raise Refused("There is no such file.")
        path = _folder() / "files" / draft_id / draft["attachments"][index]["key"]
        try:
            with path.open("rb") as file:
                file.seek(offset)
                return file.read(length)
        except OSError as error:
            raise Refused("The file is gone.") from error


def shown(draft: dict[str, Any]) -> dict[str, Any]:
    """For the app and the agent: without what is only kept here."""
    return {**{key: value for key, value in draft.items() if key not in ("heard", "handed")}, "attachments": [{key: file[key] for key in ("name", "size", "sha256")} for file in draft["attachments"]]}
