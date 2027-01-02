"""Email drafts, kept until the person decides.

There is no way to send from here: no password, no mail server, no route for
it. The Conduit Quiet app reads a draft, shows all of it, and sends what it
showed itself. What this keeps straight is which version is the latest, and
that one device at a time sends it.
"""

from __future__ import annotations

import functools
import hashlib
import json
import logging
import math
import os
import re
import secrets
import shutil
import sqlite3
import time
import unicodedata
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Callable, Iterator

from hermes_constants import get_hermes_home

try:
    import fcntl
except ImportError:  # Windows
    fcntl = None

logger = logging.getLogger(__name__)

TEXTS = ("subject", "body")
PEOPLE = ("to", "cc", "bcc")
STATES = ("draft", "declined", "sending", "sent", "uncertain")
DRAFT_ID = re.compile(r"draft-[0-9a-f]{20}")
_KEY = re.compile(r"[0-9a-f]{16}")
_PLAIN = r"[^\s@<>,;\"]+@[^\s@<>,;\"]+\.[^\s@<>,;\"]+"
# A quote inside a name is a letter of it, as in the Hebrew for Ltd or Dr.
ADDRESS = re.compile(rf'(?P<name>"(?:[^"\\]|\\.)*"|[^<>,;]*)\s*<(?P<in>{_PLAIN})>|(?P<alone>{_PLAIN})')
MESSAGE_ID = re.compile(r"<[!-;=?-~]+@[!-;=?-~]+>")
MOST_PEOPLE = 100
MOST_PERSON = 400
MOST_BODY = 200_000
MOST_SUBJECT = 500
MOST_FILES = 10
MOST_QUOTE = 20_000
MOST_ID = 300
_ANSWERS = re.compile(r"(re|aw|sv|antw|השב|תגובה)\s*:", re.IGNORECASE)
# iCloud takes 20 MB a message, and files grow by a third on the way.
MOST_BYTES = 14_000_000
# Waiting for the person, in one chat. Nobody reads more.
MOST_WAITING = 50
# All chats' together, whatever became of them, and everything that is kept.
MOST_DRAFTS = 1000
MOST_KEPT = 300_000_000
# A device that sends says so every half minute, and none of its waits on a
# mail server is longer than three. One silent for this long has stopped.
STALE = 10 * 60
# How long after its last change a draft that was sent or declined keeps the
# copies of its files, then its text; any other keeps both; and how it ended
# is known.
FILES_KEPT = 24 * 3600
TEXT_KEPT = 7 * 24 * 3600
WAITING_KEPT = 30 * 24 * 3600
STATE_KEPT = 90 * 24 * 3600


class Refused(ValueError):
    """What is wrong, in words for whoever asked."""


class Gone(Refused):
    """There is no such draft, or not any more."""

    def __init__(self, words: str, state: str | None = None) -> None:
        super().__init__(words)
        self.state = state


class Conflict(Refused):
    """The draft isn't what the app thought it was."""


class Elsewhere(Refused):
    """The draft is another chat's."""

    def __init__(self, state: str) -> None:
        super().__init__("That draft belongs to another chat. It can be read, changed and sent only there.")
        self.state = state


class Unsure(Refused):
    """It can't be said, or done, right now."""


def _own(folder: Path) -> Path:
    """For this user alone, also when it was there before."""
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    if folder.stat().st_mode & 0o077:
        folder.chmod(0o700)
    return folder


def _folder() -> Path:
    return _own(Path(get_hermes_home()) / "quiet-mail")


def _files(draft_id: str) -> Path:
    if not DRAFT_ID.fullmatch(draft_id):
        raise Gone(_missing())
    return _folder() / "files" / draft_id


def _copy(draft_id: str, key: Any) -> Path:
    """Where a copy is. The key comes out of the store, which others of this
    user's programs can write to."""
    if not isinstance(key, str) or not _KEY.fullmatch(key):
        raise Refused("The file is gone.")
    return _files(draft_id) / key


# When each bot's store was last swept.
_swept: dict[Path, float] = {}


def _open(path: Path) -> sqlite3.Connection:
    """The store, with the one change that is made at a time begun."""
    db = sqlite3.connect(path, timeout=5, isolation_level=None)
    try:
        os.chmod(path, 0o600)
        # What is deleted is overwritten, not only forgotten.
        db.execute("PRAGMA secure_delete = ON")
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS drafts (id TEXT PRIMARY KEY, session TEXT, state TEXT, updated REAL, draft TEXT)")
        if {one[1] for one in db.execute("PRAGMA table_info(drafts)")} == {"id", "session", "updated", "draft"}:
            _bring_over(db)
        db.execute("SELECT id, session, state, updated, draft FROM drafts LIMIT 1").fetchall()
        db.execute("CREATE INDEX IF NOT EXISTS of_session ON drafts (session, state)")
        db.execute("CREATE INDEX IF NOT EXISTS by_age ON drafts (state, updated)")
    except BaseException:
        db.close()
        raise
    return db


def _bring_over(db: sqlite3.Connection) -> None:
    """Version 0.1 kept a draft's state in its text alone."""
    db.execute("ALTER TABLE drafts ADD COLUMN state TEXT")
    for draft_id, text in db.execute("SELECT id, draft FROM drafts").fetchall():
        try:
            state = json.loads(text)["state"]
        except (ValueError, TypeError, KeyError, RecursionError):
            state = None
        # What is no draft says so once it is read.
        db.execute("UPDATE drafts SET state = ? WHERE id = ?", (state if state in STATES else "draft", draft_id))
    db.execute("COMMIT")
    db.execute("BEGIN IMMEDIATE")


def _inode(path: Path) -> int:
    try:
        return path.stat().st_ino
    except FileNotFoundError:
        return 0


def _opened(path: Path) -> tuple[sqlite3.Connection, int]:
    """The store that is in place, and which file that is: another process
    can set one aside, and begin anew, at any moment."""
    for _ in range(10):
        inode = _inode(path)
        try:
            db = _open(path)
        except (sqlite3.DatabaseError, OSError) as error:
            # Whatever went wrong with one that was moved meanwhile.
            if _inode(path) != inode:
                continue
            # Also one of another make, which hasn't the columns.
            if not isinstance(error, sqlite3.DatabaseError) or _code(error) not in (sqlite3.SQLITE_CORRUPT, sqlite3.SQLITE_NOTADB, sqlite3.SQLITE_ERROR):
                raise
            _set_aside(inode)
            continue
        if inode and _inode(path) == inode:
            return db, inode
        db.close()
    raise Unsure("The drafts are in use right now. Try again in a moment.")


def _set_aside(inode: int) -> None:
    """Keeps a store that can't be read, out of the way, unless another
    process has done so by now. One of them at a time looks and moves it."""
    folder = os.open(_folder(), os.O_RDONLY) if fcntl else None
    try:
        if folder is not None:
            fcntl.flock(folder, fcntl.LOCK_EX)
        if not inode or _inode(_folder() / "drafts.db") != inode:
            return
        aside = _own(_folder() / f"damaged-{time.strftime('%Y%m%d-%H%M%S')}-{secrets.token_hex(3)}")
        for name in ("drafts.db", "drafts.db-journal", "drafts.db-wal", "drafts.db-shm", "files"):
            if (_folder() / name).exists():
                os.replace(_folder() / name, aside / name)
    finally:
        if folder is not None:
            os.close(folder)
    logger.error("The store of email drafts was damaged. It was set aside as %s, and a new one begun.", aside)


def _asides() -> list[Path]:
    return sorted(one for one in _folder().glob("damaged-*") if one.is_dir() and not one.is_symlink())


def _missing() -> str:
    words = "There is no draft with that id."
    aside = [one.name for one in _asides()]
    return f"{words} The drafts from before were damaged and set aside on the Hermes host, in quiet-mail/{aside[-1]}." if aside else words


@contextmanager
def _store() -> Iterator[sqlite3.Connection]:
    """One change at a time, whichever process makes it."""
    try:
        path = _folder() / "drafts.db"
        db, inode = _opened(path)
        try:
            if time.monotonic() - _swept.get(path, -math.inf) > 3600:
                _sweep(db)
            yield db
            db.execute("COMMIT")
        except sqlite3.DatabaseError as error:
            if _code(error) not in (sqlite3.SQLITE_CORRUPT, sqlite3.SQLITE_NOTADB):
                raise
            db.close()
            _set_aside(inode)
            raise Unsure("The drafts kept here were damaged. They were set aside, and new ones can be made: try again.") from error
        finally:
            # With a change that wasn't committed, back to before it.
            db.close()
    except sqlite3.DatabaseError as error:
        if _code(error) in (sqlite3.SQLITE_BUSY, sqlite3.SQLITE_LOCKED):
            raise Unsure("The drafts are in use right now. Try again in a moment.") from error
        logger.warning("The store of email drafts can't be used.", exc_info=True)
        raise Unsure(f"The drafts can't be read or kept right now: {error}.") from error
    except OSError as error:
        logger.warning("The store of email drafts can't be used.", exc_info=True)
        raise Unsure(f"The drafts can't be read or kept right now: {error.strerror}.") from error


def _code(error: sqlite3.DatabaseError) -> int:
    return (getattr(error, "sqlite_errorcode", 0) or 0) & 0xFF


def _sweep(db: sqlite3.Connection) -> None:
    """Lets go of what was kept long enough."""
    _swept[_folder() / "drafts.db"] = time.monotonic()
    now = time.time()
    settled, files = "state IN ('sent', 'declined')", _folder() / "files"
    db.execute("DELETE FROM drafts WHERE updated < ?", (now - STATE_KEPT,))
    db.execute(f"UPDATE drafts SET draft = '' WHERE draft != '' AND updated < CASE WHEN {settled} THEN ? ELSE ? END", (now - TEXT_KEPT, now - WAITING_KEPT))
    if files.exists():
        kept = {one for (one,) in db.execute(f"SELECT id FROM drafts WHERE draft != '' AND NOT ({settled} AND updated < ?)", (now - FILES_KEPT,))}
        for folder in files.iterdir():
            if folder.name not in kept:
                shutil.rmtree(folder, ignore_errors=True)
    for aside in _asides():
        if aside.stat().st_mtime < now - WAITING_KEPT:
            shutil.rmtree(aside, ignore_errors=True)


def _size() -> int:
    """All that is kept, small files as what they take on a disk."""
    return sum(max(os.lstat(os.path.join(folder, name)).st_size, 4096) for folder, _, names in os.walk(_folder()) for name in names)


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


def _begun(draft_id: Any, sessions: list[str]) -> str:
    """Where a draft was begun, seen from this chat. Looked up before the
    store is taken for a change: Hermes' own can be slow to answer, and whose
    a draft is never changes."""
    if not isinstance(draft_id, str) or not DRAFT_ID.fullmatch(draft_id):
        raise Gone(_missing())
    with _store() as db:
        row = db.execute("SELECT session FROM drafts WHERE id = ?", (draft_id,)).fetchone()
    if row is None:
        raise Gone(_missing())
    begun = _Chat(sessions).has(row[0])
    if begun is None:
        raise Elsewhere(_state(draft_id))
    return begun


def _agents(draft_id: Any, session: str | None) -> str:
    """For the agent, who has to be in the chat itself. One that nobody noted
    the chat of is the person's: its card still shows it."""
    begun = _begun(draft_id, [session or ""])
    if begun == "unknown":
        raise Elsewhere(_state(draft_id))
    return begun


def _state(draft_id: str) -> str:
    with _store() as db:
        try:
            return _read(db, draft_id)["state"]
        except Gone as gone:
            return gone.state or "draft"


# By the state it was in when its text was let go of.
_ENDED = {
    "sent": "It was sent. Its text isn't kept any more.", "declined": "It was declined and never sent. Its text isn't kept any more.",
    "uncertain": "It may have been sent, and the person never said. Its text isn't kept any more.",
}
_ENDED["sending"] = _ENDED["uncertain"]


def _read(db: sqlite3.Connection, draft_id: str, begun: str = "") -> dict[str, Any]:
    row = db.execute("SELECT draft, state FROM drafts WHERE id = ?", (draft_id,)).fetchone()
    if row is None:
        raise Gone(_missing())
    if not row[0]:
        raise Gone(_ENDED.get(row[1], "It waited for a month and was never sent. Its text isn't kept any more."), "uncertain" if row[1] == "sending" else row[1])
    return {**_now(draft_id, row[0]), "begun": begun}


def _now(draft_id: str, text: str) -> dict[str, Any]:
    try:
        draft = json.loads(text)
        is_whole = _is_whole(draft) and draft["id"] == draft_id
    except (ValueError, TypeError, KeyError, RecursionError):
        is_whole = False
    if not is_whole:
        raise Gone("This draft was damaged and can't be read any more.")
    if draft["state"] == "sending" and _silence(draft) > STALE:
        draft["state"] = _unsent(draft)
    return draft


def _is_whole(draft: dict[str, Any]) -> bool:
    """Whether it is as it is written here."""
    def texts(some: Any) -> bool:
        return isinstance(some, list) and all(isinstance(one, str) for one in some)

    reply = draft["reply"]
    return (
        draft["state"] in STATES and type(draft["revision"]) is int and isinstance(draft["edited_by_person"], bool)
        and all(texts(draft[key]) for key in (*PEOPLE, "handed")) and all(isinstance(draft[key], str) for key in TEXTS)
        and (reply is None or isinstance(reply, dict)) and isinstance(draft["claimed_by"], (str, type(None)))
        and isinstance(draft.get("hidden", {}), dict) and all(type(one) is int for one in draft.get("hidden", {}).values())
        and len(draft["heard"]) == 2 and all(type(one) in (int, float) for one in (*draft["heard"], draft["since"]))
        and isinstance(draft["attachments"], list) and all(
            _KEY.fullmatch(file["key"]) and isinstance(file["name"], str) and type(file["size"]) is int and isinstance(file["sha256"], str)
            for file in draft["attachments"])
    )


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
    db.execute(
        "INSERT INTO drafts (id, session, state, updated, draft) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET "
        "state = excluded.state, updated = excluded.updated, draft = excluded.draft",
        (draft["id"], session or "", draft["state"], time.time(), json.dumps({key: value for key, value in draft.items() if key != "begun"}, ensure_ascii=False)),
    )


# What `visible` goes by. The app has the same lists and the same rule
# (QuietMailText), and tests/visible.json holds both to it: a change here is a
# change there.
_RANGES = {
    # These draw nothing, wherever they are.
    "nothing": ((0x00AD, 0x00AD), (0x034F, 0x034F), (0x115F, 0x1160), (0x17B4, 0x17B5), (0x200B, 0x200B), (0x202A, 0x202E), (0x2060, 0x206F),
                (0x2800, 0x2800), (0x3164, 0x3164), (0xFDD0, 0xFDEF), (0xFEFF, 0xFEFF), (0xFFA0, 0xFFA0), (0xFFF0, 0xFFFC), (0x13430, 0x1345F),
                (0x16FE4, 0x16FE4), (0x1BCA0, 0x1BCA3), (0x1D159, 0x1D159), (0x1D173, 0x1D17A), (0xE0000, 0xE0FFF)),
    # Signs of Arabic that Unicode counts as format characters.
    "sign": ((0x0600, 0x0605), (0x06DD, 0x06DD), (0x0890, 0x0891), (0x08E2, 0x08E2)),
    "emoji": ((0x00A9, 0x00A9), (0x00AE, 0x00AE), (0x203C, 0x203C), (0x2049, 0x2049), (0x2122, 0x2122), (0x2139, 0x2139), (0x2194, 0x21AA),
              (0x231A, 0x23FF), (0x24C2, 0x24C2), (0x25AA, 0x25FE), (0x2600, 0x27BF), (0x2934, 0x2935), (0x2B05, 0x2B55), (0x3030, 0x3030),
              (0x303D, 0x303D), (0x3297, 0x3299), (0x1F000, 0x1F3FA), (0x1F400, 0x1FAFF)),
    "tone": ((0x1F3FB, 0x1F3FF),),
    # Alphabets whose letters look different beside a joiner.
    "joined": ((0x0600, 0x08FF), (0x0900, 0x0DFF), (0x1000, 0x109F), (0x1780, 0x18AF), (0x1A00, 0x1CFF), (0xA840, 0xABFF), (0xFB50, 0xFDFF),
               (0xFE70, 0xFEFC), (0x11000, 0x11FFF), (0x1E900, 0x1E95F)),
    "arabic": ((0x0600, 0x08FF),),
    "mongolian": ((0x1820, 0x18AA),),
    "han": ((0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF), (0x20000, 0x3FFFD)),
    # Signs with a second shape.
    "shaped": ((0x2200, 0x22FF), (0x2A00, 0x2AFF), (0x3001, 0x3002), (0xFF01, 0xFF1F)),
    "right": ((0x0590, 0x08FF), (0xFB1D, 0xFDFF), (0xFE70, 0xFEFC), (0x10800, 0x10FFF), (0x1E800, 0x1EFFF)),
    "turn": ((0x061C, 0x061C), (0x200E, 0x200F)),
    "joiner": ((0x200C, 0x200D),),
    "selector": ((0x180B, 0x180F), (0xFE00, 0xFE0F), (0xE0100, 0xE01EF)),
}
_FLAGS = tuple("".join(chr(0xE0000 + ord(one)) for one in flag) + "\U000E007F" for flag in ("gbeng", "gbsct", "gbwls"))
# Rare shapes of a letter: enough for the names in an email, and no more.
MOST_SHAPES = 16
MOST_MARKS = 8
MOST_BLANKS = 40
MOST_LINES = 10


@functools.lru_cache(1 << 14)
def _kinds(one: str) -> frozenset[str]:
    """What a character is to `visible`."""
    code, kind = ord(one), unicodedata.category(one)
    found = {name for name, ranges in _RANGES.items() if any(first <= code <= last for first, last in ranges)}
    if kind[0] in "LM":
        found.add("letter")
    if kind[0] == "M":
        found.add("mark")
    if kind == "Zs" or one == "\t":
        found.add("blank")
    # One that is only newer than this Python draws a box at least.
    if kind in ("Cc", "Cs", "Co") and one not in "\n\t" or kind == "Cf" and "sign" not in found or code & 0xFFFE == 0xFFFE:
        found.add("nothing")
    return frozenset(found)


def visible(text: str) -> tuple[str, int]:
    """Only what shows, and how much else there was, so that what the person
    reads is all there is. What languages and emoji need stays, where it does
    something and once."""
    text, hidden = re.sub("\r\n?|[\u2028\u2029]", "\n", text), 0
    # One thing taken out can leave its neighbor with nothing to do. Whoever
    # builds more than a few such steps loses all of them.
    for is_last in (False, False, False, True):
        text, more = _showing(text, is_last)
        hidden += more
        if not more:
            break
    return _spaced(text, hidden)


def _showing(text: str, is_strict: bool) -> tuple[str, int]:
    """With `is_strict` nothing stays that only changes its neighbors."""
    passing = {"blank", "turn", "joiner", "selector", "nothing"}
    turns_matter = any("right" in kinds and "letter" in kinds for kinds in map(_kinds, set(text)))
    # For each, the next that stands for itself.
    following, next_one = [], "\n"
    for one in reversed(text):
        following.append(next_one)
        if passing.isdisjoint(_kinds(one)):
            next_one = one
    following.reverse()

    kept: list[str] = []
    last, has_turned, shapes, marks, flag = "\n", False, 0, 0, 0
    for index, one in enumerate(text):
        kinds = _kinds(one)
        before, after = kept[-1] if kept else "\n", text[index + 1] if index + 1 < len(text) else "\n"
        beside, beyond = _kinds(before), _kinds(after)
        if flag:
            flag -= 1
            shows = True
        elif one == "\U0001F3F4" and text[index + 1:index + 7] in _FLAGS:
            flag, shows = 6, True
        elif "turn" in kinds:
            # Between letters, and where nothing is written from right to
            # left, it changes nothing.
            ends = [end for end in (last, following[index]) if end != "\n"]
            shows = turns_matter and not has_turned and not is_strict and (any("letter" not in _kinds(end) for end in ends) or last == "\n" and bool(ends))
            has_turned = has_turned or shows
        elif "joiner" in kinds:
            is_wide = one == "\u200D"
            shows = not is_strict and (
                is_wide and (not beside.isdisjoint(("emoji", "tone")) or before == "\uFE0F") and "emoji" in beyond
                or beside >= {"joined", "letter"} and (beyond >= {"joined", "letter"} or is_wide and "arabic" in beside and "letter" not in beyond))
        elif "selector" in kinds:
            if is_strict:
                shows = False
            elif one in "\uFE0E\uFE0F":
                shows = after == "\u20E3" if before in "0123456789#*" else "emoji" in beside
            elif one < "\u1900":
                shows = "mongolian" in beside and (one != "\u180E" or "mongolian" in beyond)
            else:
                shows = shapes < MOST_SHAPES and ("han" in beside and (one <= "\uFE02" or "\U000E0100" <= one <= "\U000E011F")
                                                  or one == "\uFE00" and "shaped" in beside)
                shapes += shows
        elif "mark" in kinds and "nothing" not in kinds:
            marks += 1
            # The same point twice is drawn over itself.
            shows = marks <= MOST_MARKS and not (one == before and unicodedata.combining(one))
        else:
            shows = "nothing" not in kinds
            marks = 0 if shows else marks
        if shows:
            kept.append(one)
            if passing.isdisjoint(kinds):
                last, has_turned = one, False
    return "".join(kept), len(text) - len(kept)


def _spaced(text: str, hidden: int) -> tuple[str, int]:
    """Blanks as they look: none at the end of a line, and one kind of them
    in a row."""
    def run(found: re.Match[str]) -> str:
        nonlocal hidden
        blanks, before, after = found[0], text[:found.start()][-1:], text[found.end():found.end() + 1]
        if after in ("", "\n"):
            left = ""
        elif len(blanks) > 1:
            kind = next(one for one in "\t\u3000 " if one in blanks or one == " ")
            left = kind * min(MOST_BLANKS, len(blanks) if kind == " " else blanks.count(kind))
        elif blanks in "\u00A0\u202F":
            # What holds a number to its unit, and French to its signs.
            left = blanks if any(one not in ("", "\n") and "letter" not in _kinds(one) for one in (before, after)) else " "
        else:
            left = blanks
        # A blank or two too many is how people write.
        hidden += len(blanks) - len(left) if len(blanks) - len(left) > 3 else 0
        return left

    text = "".join(" " if "blank" in _kinds(one) and one not in "\t \u00A0\u202F\u3000" else one for one in text)
    text = re.sub("[\t \u00A0\u202F\u3000]+", run, text)
    fewer = re.sub(rf"\n{{{MOST_LINES + 1},}}", "\n" * MOST_LINES, text).strip("\n")
    return fewer, hidden + (len(text) - len(fewer) if len(text) - len(fewer) > 3 else 0)


def _says_another(name: str, address: str) -> bool:
    """Whether a name reads like another address or site, as the app warns
    of: `mei@example.com <x@other.example>`."""
    plain = "".join(one for one in unicodedata.normalize("NFKD", name.lower()) if unicodedata.category(one) != "Mn")
    address = address.lower()
    if "@" in plain:
        return address not in plain
    mailbox, domain = address.rsplit("@", 1)
    for word in re.split(r"[ ,()<>\"']+", plain):
        labels = word.split(".")
        # `paypal.com`, not `J. Smith` or `Mei, Ph.D.`
        if len(labels) > 1 and all(labels) and len(labels[-1]) > 1 and len(labels[-2]) > 1 and labels[-1].isalpha():
            if not f".{domain}".endswith(f".{word}") and word != mailbox:
                return True
    return False


def _person(key: str, given: str, is_persons: bool) -> str:
    """One recipient, as it was written, if it can be read in one way only."""
    one = given.strip()
    if is_persons:
        one = visible(one)[0]
    found = ADDRESS.fullmatch(one) if len(one) <= MOST_PERSON and not re.search(r"[\x00-\x1f\x7f]", one) else None
    if not found:
        raise Refused(f"{key}: {one[:MOST_PERSON]!r} isn't one email address. Write each as name@example.com or Name <name@example.com>.")
    name, address = found["name"] or "", found["in"] or found["alone"]
    seen, hidden = visible(one)
    if hidden or "\n" in seen or any(unicodedata.category(letter)[0] == "C" for letter in address):
        raise Refused(f"{key}: {one!r} has characters in it that don't show. Write it without them.")
    # What the person wrote, the app warned them of.
    if not is_persons and _says_another(name, address):
        raise Refused(f"{key}: the name in {one!r} reads like another address than the one it goes to. Leave the name out, or write who it is.")
    return seen


def _clean(given: dict[str, Any], is_persons: bool = False) -> dict[str, Any]:
    """The fields that were given, checked. The app checks again, harder."""
    found: dict[str, Any] = {}
    for key in PEOPLE:
        if given.get(key) is None:
            continue
        people = [given[key]] if isinstance(given[key], str) else given[key]
        if not isinstance(people, list) or not all(isinstance(one, str) for one in people):
            raise Refused(f"{key} is a list of addresses.")
        if len(people) > MOST_PEOPLE:
            raise Refused(f"{key} takes {MOST_PEOPLE} addresses at most.")
        found[key] = [_person(key, one, is_persons) for one in people if one.strip()]
    for key, most in zip(TEXTS, (MOST_SUBJECT, MOST_BODY)):
        if given.get(key) is None:
            continue
        text = given[key]
        if not isinstance(text, str) or len(text) > most:
            raise Refused(f"{key} is text of {most} characters at most.")
        found[key], hidden = visible(text)
        # The card says how much was taken out of what the agent wrote.
        found.setdefault("hidden", {})[key] = 0 if is_persons else hidden
        if key == "subject" and "\n" in found[key]:
            raise Refused("The subject is one line.")
    if given.get("reply") is not None:
        found["reply"] = _reply(given["reply"])
    return found


def _one_line(value: Any, most: int = MOST_PERSON) -> str:
    return re.sub(r"\s+", " ", visible(value[:most])[0]).strip() if isinstance(value, str) else ""


def _is_message_id(text: Any) -> bool:
    return isinstance(text, str) and len(text) <= MOST_ID and bool(MESSAGE_ID.fullmatch(text))


def _reply(given: Any) -> dict[str, Any] | None:
    """The email this one answers, as the agent read it. It is shown beside
    the draft and threads it, and is taken for nothing more."""
    if not given:
        return None
    if not isinstance(given, dict):
        raise Refused("reply is what you read of the email you answer: message_id, from, subject and the rest.")
    message_id = str(given.get("message_id") or "")[:MOST_ID + 2].strip()
    if not _is_message_id(message_id):
        raise Refused("reply.message_id is the one Message-ID header of the email you answer, with its < and >.")
    if not isinstance(given.get("all"), bool):
        raise Refused("Say in reply.all whether this goes to everyone on that email (true) or only to who wrote it (false).")
    people = {}
    for key in ("to", "cc"):
        some = given.get(key) or []
        people[key] = [_one_line(one) for one in ([some] if isinstance(some, str) else some if isinstance(some, list) else [])[:MOST_PEOPLE]]
    quote = given.get("quote")
    quote, hidden = visible(quote[:MOST_QUOTE]) if isinstance(quote, str) else ("", 0)
    return {
        # The ids before this one are no more than that email's own business:
        # every mail app joins an answer by the id of what it answers, and
        # twenty ids nobody reads had room for pages of text.
        "message_id": message_id, "references": [], "all": given["all"],
        "from": _one_line(given.get("from")), "reply_to": _one_line(given.get("reply_to")), **people,
        "subject": _one_line(given.get("subject"), MOST_SUBJECT), "date": _one_line(given.get("date"), 100),
        "quote": quote, "hidden": hidden,
    }


def _answer_headers(draft: dict[str, Any], fields: dict[str, Any]) -> None:
    """What a reply takes from the email it answers when the agent leaves it
    out: who wrote it, and its subject."""
    reply = fields.get("reply")
    if not reply:
        return
    if not reply["all"] and "to" not in fields and not draft["to"]:
        writer = reply["reply_to"] or reply["from"]
        found = ADDRESS.fullmatch(writer)
        # A name that reads like another address stays where it was read.
        if found and found["in"] and _says_another(found["name"], found["in"]):
            writer = found["in"]
        fields.update(_clean({"to": [writer]}))
    if "subject" not in fields and not draft["subject"] and reply["subject"]:
        fields["subject"] = reply["subject"] if _ANSWERS.match(reply["subject"]) else f"Re: {reply['subject']}"


def _taken(paths: Any, take: Callable[[str, int], tuple[str, bytes]]) -> list[tuple[dict[str, Any], bytes]]:
    """The files themselves, so what the person looked at is what goes,
    whatever happens to the original."""
    paths = [paths] if isinstance(paths, str) else paths
    if not isinstance(paths, list) or not all(isinstance(one, str) for one in paths):
        raise Refused("attachments is a list of paths to files on this computer.")
    if len(paths) > MOST_FILES:
        raise Refused(f"{MOST_FILES} files at most.")
    files: list[tuple[dict[str, Any], bytes]] = []
    room = MOST_BYTES
    for one in paths:
        name, data = take(one, room)
        room -= len(data)
        if room < 0:
            raise Refused(f"The files are over {MOST_BYTES // 1_000_000} MB together, more than an email takes.")
        name, hidden = visible(name)
        name = name.replace("\n", " ").strip()[-255:] or "file"
        files.append(({"key": secrets.token_hex(8), "name": name, "hidden": hidden, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}, data))
    return files


def _keep_files(draft_id: str, files: list[tuple[dict[str, Any], bytes]]) -> None:
    for file, data in files:
        _own(_folder() / "files")
        path = _own(_files(draft_id)) / file["key"]
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as copy:
            copy.write(data)


def _drop_files(draft_id: str, files: list[dict[str, Any]]) -> None:
    for file in files:
        _copy(draft_id, file["key"]).unlink(missing_ok=True)


def _set_state(draft: dict[str, Any], state: str, device: str | None = None) -> None:
    draft.update(state=state, since=time.time(), claimed_by=device)
    _hear(draft)


def _hear(draft: dict[str, Any]) -> None:
    draft["heard"] = [time.time(), time.monotonic()]


def save(given: dict[str, Any], session: str | None, take: Callable[[str, int], tuple[str, bytes]]) -> dict[str, Any]:
    """The agent's: a new draft, or changes to one nobody sent. `take` reads a
    file that it may attach."""
    fields = _clean(given)
    draft_id = given.get("draft_id") or None
    begun = _agents(draft_id, session) if draft_id else ""
    files = None if given.get("attachments") is None else _taken(given["attachments"], take)
    chat = [] if draft_id else _whole_chat(session or "")
    before: list[dict[str, Any]] = []
    with _store() as db:
        if draft_id:
            draft = _read(db, draft_id, begun)
            if draft["state"] in ("sending", "sent", "uncertain"):
                raise Refused({
                    "sending": "The person is sending this draft right now, so it can't be changed.",
                    "sent": "This draft was sent, so it can't be changed. Make a new one for another email.",
                    "uncertain": "This draft may have been sent, so it can't be changed. Ask the person before you draft it again.",
                }[draft["state"]])
        else:
            draft = {"id": "draft-" + secrets.token_hex(10), "revision": 0, "to": [], "cc": [], "bcc": [], "subject": "", "body": "",
                     "reply": None, "attachments": [], "handed": []}
        _make_room(db, chat, sum(len(data) for _, data in files or []))
        _answer_headers(draft, fields)
        if files is not None:
            before, draft["attachments"] = draft["attachments"], [file for file, _ in files]
        draft.update({**fields, "hidden": {**draft.get("hidden", {}), **fields.get("hidden", {})}})
        draft["revision"] += 1
        draft["edited_by_person"] = False
        _set_state(draft, "draft")
        try:
            _keep_files(draft["id"], files or [])
            _write(db, draft, session)
        except BaseException:
            _drop_files(draft["id"], [file for file, _ in files or []])
            raise
    _drop_files(draft["id"], before)
    return draft


def _whole_chat(session: str) -> list[str]:
    """The sessions that count as one with this: a side task's drafts are its
    chat's too. Hermes is asked only when there are enough drafts to matter,
    and if it can't say, a session stands for itself."""
    with _store() as db:
        owners = [one for one, in db.execute("SELECT session FROM drafts WHERE state = 'draft' AND draft != ''")]
    if len(owners) < MOST_WAITING:
        return [session]
    chat = _Chat([session])
    try:
        return [session, *(one for one in set(owners) - {session} if chat.has(one) not in (None, "unknown"))]
    except Unsure:
        return [session]


def _make_room(db: sqlite3.Connection, chat: list[str], more: int) -> None:
    """With the sessions of its chat for a new draft."""
    _sweep(db)
    if chat:
        waiting = db.execute(f"SELECT count(*) FROM drafts WHERE session IN ({', '.join('?' * len(chat))}) AND state = 'draft' AND draft != ''", chat).fetchone()[0]
        if waiting >= MOST_WAITING:
            raise Refused(f"{waiting} drafts of this chat wait for the person already. Change one of them by its draft_id, or ask them to send or decline some.")
        if db.execute("SELECT count(*) FROM drafts WHERE draft != ''").fetchone()[0] >= MOST_DRAFTS:
            raise Refused(f"There are {MOST_DRAFTS} drafts here, the most that are kept. Ask the person to decline the ones they don't need, which makes room after a week, or to clear them out on the Hermes host: the plugin's README says how.")
    if _size() + more > MOST_KEPT:
        raise Refused(f"The drafts and their files take {MOST_KEPT // 1_000_000} MB, the most that is kept here. "
                      "Ask the person to send or decline some: their files go a day later. The plugin's README says how to clear it at once.")


def look(draft_id: str, session: str | None) -> dict[str, Any]:
    """The agent's: how one stands."""
    begun = _agents(draft_id, session)
    with _store() as db:
        return _read(db, draft_id, begun)


def get(draft_id: str, sessions: list[str]) -> dict[str, Any]:
    begun = _begun(draft_id, sessions)
    with _store() as db:
        return _read(db, draft_id, begun)


def of_chat(sessions: list[str]) -> list[dict[str, Any]]:
    """A chat's own drafts, the newest first."""
    with _store() as db:
        owners = [one for (one,) in db.execute("SELECT DISTINCT session FROM drafts WHERE draft != ''")]
    chat = _Chat(sessions)
    own = [one for one in owners if chat.has(one) == ""]
    found = []
    with _store() as db:
        for draft_id, text in db.execute(
            f"SELECT id, draft FROM drafts WHERE session IN ({', '.join('?' * len(own))}) AND draft != '' ORDER BY rowid DESC LIMIT 50", own,
        ).fetchall():
            try:
                found.append({**_now(draft_id, text), "begun": ""})
            except Gone:
                continue
    return found


def _expect(draft: dict[str, Any], revision: int) -> None:
    if draft["revision"] != revision:
        raise Conflict("The draft was changed.")


def edit(draft_id: str, sessions: list[str], revision: int, given: dict[str, Any], keeps: list[int]) -> dict[str, Any]:
    """The person's own version, from the app. Files can only be taken off."""
    fields = _clean(given, is_persons=True)
    begun = _begun(draft_id, sessions)
    with _store() as db:
        draft = _read(db, draft_id, begun)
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
    begun = _begun(draft_id, sessions)
    with _store() as db:
        draft = _read(db, draft_id, begun)
        _expect(draft, revision)
        state = draft["state"]
        # Its first claim's answer was lost. Past its last line it asks the person.
        mine = state == "sending" and draft["claimed_by"] == device and device not in draft["handed"]
        if not (state in ("draft", "declined") or mine or (again and state == "uncertain")):
            raise Conflict("The draft was sent, or is being sent from another device.")
        if not all(_copy(draft_id, file["key"]).is_file() for file in draft["attachments"]):
            raise Refused("The files of this draft aren't kept any more. Take them off, or ask for a new draft.")
        _set_state(draft, "sending", device)
        _write(db, draft)
    return draft


def renew(draft_id: str, sessions: list[str], device: str, last: bool) -> dict[str, Any]:
    """The device is still at it. With ``last`` it asks to send the last
    line, before which nothing was sent: only a yes from here lets it, and
    from then on nobody else is told that it didn't go."""
    begun = _begun(draft_id, sessions)
    with _store() as db:
        draft = _read(db, draft_id, begun)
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
    begun = _begun(draft_id, sessions)
    with _store() as db:
        draft = _read(db, draft_id, begun)
        now = draft["state"]
        if now == state:
            return draft
        if state == "declined":
            if now != "draft":
                raise Conflict("The draft isn't waiting any more.")
        elif now == "sent":
            raise Conflict("The draft was sent.")
        elif state == "sent" and now in ("draft", "declined"):
            raise Conflict("No device had the turn to send this draft.")
        elif now in ("draft", "declined"):
            return draft
        elif state == "sent" and (now == "uncertain" or device in draft["handed"]):
            # It went, or the person says that it did, whoever has the turn by
            # now: that one is stopped before its last line.
            pass
        elif draft["claimed_by"] != device:
            raise Conflict("The draft is another device's.")
        elif state == "sent":
            raise Conflict("This device didn't ask to send the last line, without which nothing goes.")
        elif state == "draft":
            draft["handed"] = [one for one in draft["handed"] if one != device]
            state = _unsent(draft)
        _set_state(draft, state, None if state in ("draft", "declined") else device)
        _write(db, draft)
    return draft


def read_file(draft_id: str, sessions: list[str], index: int, revision: int, offset: int, length: int) -> bytes:
    begun = _begun(draft_id, sessions)
    with _store() as db:
        draft = _read(db, draft_id, begun)
        _expect(draft, revision)
        if not 0 <= index < len(draft["attachments"]):
            raise Refused("There is no such file.")
        path = _copy(draft_id, draft["attachments"][index]["key"])
        try:
            with os.fdopen(os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)), "rb") as file:
                file.seek(offset)
                return file.read(length)
        except OSError as error:
            raise Refused("The file isn't kept any more.") from error


def shown(draft: dict[str, Any]) -> dict[str, Any]:
    """For the app and the agent: without what is only kept here."""
    files = draft["attachments"]
    return {
        **{key: value for key, value in draft.items() if key not in ("heard", "handed")},
        "attachments": [{key: file[key] for key in ("name", "size", "sha256")} for file in files],
        # How many characters that don't show were taken out of it.
        "hidden": sum(draft.get("hidden", {}).values()) + sum(file.get("hidden", 0) for file in files),
    }
