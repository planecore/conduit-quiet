"""Which files of this computer may go with a draft, and the reading of one.

A list of what may not be taken always misses something, so this says where a
draft takes files from, and no to the rest. What counts is the file that was
opened: where it really is, that it is an ordinary file, and that it has no
second name elsewhere. Its copy is read from that same opened file.
"""

from __future__ import annotations

import os
import re
import stat
import unicodedata
from pathlib import Path

from hermes_constants import get_default_hermes_root, get_hermes_home

from .drafts import Refused

# Under Hermes' home: what was sent to the chat or made for it. The rest of
# `cache/` has other things in it, secrets too.
MEDIA = ("cache/images", "cache/audio", "cache/videos", "cache/documents", "cache/screenshots",
         "image_cache", "audio_cache", "video_cache", "document_cache", "browser_screenshots",
         "images", "attachments", "composer-pastes")
# And where a bot of its own works; its `home` is a home like the person's.
WORK = MEDIA + ("workspace",)
# In a home, where people keep what they mean to send. Not the home itself:
# what lies loose there is anything.
USUAL = {"documents", "downloads", "desktop", "pictures", "music", "movies", "videos"}

# Never a home or a working folder.
_NEVER = ("/etc", "/proc", "/sys", "/dev", "/boot", "/run", "/var/run")
# Nor these, unless the person's home is in one, as root's is.
_SYSTEM = ("/root", "/usr", "/bin", "/sbin", "/lib", "/lib64", "/var/lib", "/var/log", "/var/db", "/var/root", "/Library", "/System")
# A Mac's and a Windows' apps keep passwords and messages in these, unhidden.
_APPS = {"library", "appdata"}

_COPIED = re.compile(r"(?:~|\.(?:bak|old|orig|save|copy|\d{1,4}))$")
_KEYS = re.compile(
    # Not a picture of somebody's ID.
    r"id_(?!.*\.(?:pdf|jpe?g|png|heic|docx?)$).*"
    r"|.*\.(?:pem|key|ppk|p8|p12|pfx|jks|keystore|kdbx?|keychain(?:-db)?|env|ovpn|netrc|pgpass|htpasswd|tfstate)"
    r"|.*\.env\..*|env|state\.db.*|shadow|passwd|htpasswd|login data|cookies"
    r"|kubeconfig|(?:.*[^a-z])?(?:auth|credentials?|secrets?|passwords?|passwd|tokens?|cookies|wallet|(?:access|api)[-_ ]?keys?"
    r"|client_secret.*|service[-_ ]?account.*|(?:recovery|backup)[-_ ]?codes?)"
    r"\.(?:json|ya?ml|toml|ini|conf|cfg|txt|csv|db|sqlite3?|dat|xml|properties|lock)"
)
_KEY_TEXT = re.compile(rb"-----BEGIN [A-Z ]{0,40}PRIVATE KEY|PuTTY-User-Key-File-")
# The same as a Windows editor may save it, with a zero beside each letter.
_WIDE_KEY_TEXT = re.compile(rb"-\x00?-\x00?B\x00?E\x00?G\x00?I\x00?N\x00? \x00?(?:[A-Z ]\x00?){0,40}P\x00?R\x00?I\x00?V\x00?A\x00?T\x00?E\x00? \x00?K\x00?E\x00?Y")

RULE = ("A draft takes ordinary files from this chat's working folder, from Documents, Downloads, Desktop, Pictures, Music, Movies or Videos "
        "in the home folder, and ones that were sent or made in the chat. Nothing hidden, nothing named like a key or a list of passwords, "
        "nothing else of Hermes' own, and nothing that lies in the home folder itself.")
BOXED = ("This chat's terminal is a sandbox or another computer, and a draft can't take files from there, nor from Hermes' computer in its place. "
         "It takes only files that were sent or made in the chat.")


def _real(path: str | Path) -> Path:
    return Path(os.path.realpath(path))


def _is_in(path: Path, folders: tuple[str, ...]) -> bool:
    return any(path.is_relative_to(one) or path.is_relative_to(_real(one)) for one in folders)


def _is_hidden(path: Path) -> bool:
    return any(part.startswith(".") for part in path.parts)


def _plain(path: Path) -> Path:
    """However its name is written: some disks take it in any case, and with
    its accents apart or together."""
    return Path(unicodedata.normalize("NFC", unicodedata.normalize("NFC", str(path)).casefold()))


def _is_usual(rest: Path) -> bool:
    """A path in a home."""
    return len(rest.parts) > 1 and not _is_hidden(rest) and rest.parts[0].casefold() in USUAL


def _is_local(task: str | None) -> bool:
    try:
        from tools.file_tools_paths import _terminal_env_type_for_task
        return _terminal_env_type_for_task(task or "default") == "local"
    except Exception:  # noqa: BLE001 - then it isn't known to be
        return False


def _home() -> Path | None:
    try:
        from hermes_constants import get_real_home
        home = _real(get_real_home())
    except Exception:  # noqa: BLE001 - an older Hermes
        home = _real(os.path.expanduser("~"))
    return None if home == Path(home.anchor) or _is_in(home, _NEVER) else home


def _work(task: str | None, session: str | None) -> Path | None:
    """The folder the person gave the chat to work in, or this Hermes: not
    where the agent's shell happens to have gone."""
    try:
        from agent.runtime_cwd import resolve_agent_cwd
        from tools.terminal_tool import resolve_task_overrides
        given = next((one for key in (session, task) if key and (one := resolve_task_overrides(key).get("cwd"))), None)
        return _real(given or resolve_agent_cwd())
    except Exception:  # noqa: BLE001 - then there is none
        return None


class _Places:
    """Where this chat's files may be."""

    def __init__(self, task: str | None, session: str | None) -> None:
        self.hermes = _real(get_hermes_home())
        self.every = {self.hermes, _real(get_default_hermes_root())}
        self.is_local = _is_local(task)
        self.home = _home() if self.is_local else None
        work = _work(task, session) if self.is_local else None
        # One with the home or Hermes in it is no folder to work in.
        if work and (_is_in(work, _NEVER) or any(one != work and one.is_relative_to(work) for one in (*self.every, self.home) if one)):
            work = None
        self.work = self.home if work and self.home and _plain(work) == _plain(self.home) else work

    def has(self, path: Path) -> bool:
        if any(_plain(path).is_relative_to(_plain(one)) for one in self.every):
            if self.is_local and path.is_relative_to(own := self.hermes / "home"):
                return _is_usual(path.relative_to(own))
            folders = WORK if self.is_local else MEDIA
            return any(path.is_relative_to(self.hermes / one) and not _is_hidden(path.relative_to(self.hermes / one)) for one in folders)
        if self.work and path.is_relative_to(own := self.work / ".hermes" / "attachments"):
            return not _is_hidden(path.relative_to(own))
        rest = path.relative_to(self.home) if self.home and path.is_relative_to(self.home) else None
        if rest and _is_usual(rest):
            return True
        # The home is no more of a folder to work in than it is a home.
        if not self.work or self.work == self.home or not path.is_relative_to(self.work):
            return False
        if rest:
            return not _is_hidden(rest) and rest.parts[0].casefold() not in _APPS
        return not _is_hidden(path) and not _is_in(path, _SYSTEM)

    def asked(self, text: str) -> Path:
        """What the agent means by it. In a sandbox it sees what was sent to
        the chat under names of its own."""
        if not self.is_local:
            try:
                from tools.credential_files import get_cache_directory_mounts
                for base in ("/root/.hermes", "~/.hermes"):
                    for mount in get_cache_directory_mounts(container_base=base):
                        if text.startswith(mount["container_path"].rstrip("/") + "/"):
                            return Path(mount["host_path"]) / text[len(mount["container_path"].rstrip("/")) + 1:]
            except Exception:  # noqa: BLE001 - then only by its name here
                pass
        elif text.startswith("~/"):
            return Path(_own_home(self.home) or "/") / text[2:]
        return Path(text)


def _own_home(home: Path | None) -> str | Path | None:
    """What `~` is to the agent's commands."""
    try:
        from hermes_constants import get_subprocess_home
        return get_subprocess_home() or home
    except Exception:  # noqa: BLE001 - an older Hermes
        return home


def _is_secret(path: Path) -> bool:
    """By its name, or by Hermes' own rules for what its tools may read and
    may write."""
    name = path.name.casefold()
    while (shorter := _COPIED.sub("", name)) != name:
        name = shorter
    if _KEYS.fullmatch(name):
        return True
    try:
        from agent.file_safety import get_read_block_error, get_write_denied_error, is_write_approval_required
        denied = get_write_denied_error(str(path))
        # Where it may write at all is not about what is in a file.
        return bool(get_read_block_error(str(path)) or is_write_approval_required(str(path)) or denied and "HERMES_WRITE_SAFE_ROOT" not in denied)
    except Exception as error:  # noqa: BLE001 - whatever went wrong, it wasn't checked
        raise Refused("This Hermes can't say which files may be read, so none can be attached.") from error


def _open(path: Path) -> int:
    """Opens a path that has no links in it, folder by folder, so that one
    put in its way since it was looked at ends it: what is open then is at
    this very path."""
    last = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0) | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_BINARY", 0)
    if os.open not in os.supports_dir_fd:
        return os.open(path, last)
    step = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC | getattr(os, "O_PATH", os.O_RDONLY)
    folder = os.open(path.anchor, step)
    try:
        for part in path.parts[1:-1]:
            inner = os.open(part, step, dir_fd=folder)
            os.close(folder)
            folder = inner
        return os.open(path.name, last, dir_fd=folder)
    finally:
        os.close(folder)


def take(text: str, most: int, task: str | None = None, session: str | None = None) -> tuple[str, bytes]:
    """The name and the bytes of a file, `most` of them and one more at most."""
    shown = repr(text[:300])
    if len(text) > 4096 or not (text.startswith("~/") or os.path.isabs(text)) or any(unicodedata.category(one) in ("Cc", "Cs") for one in text):
        raise Refused(f"{shown} isn't the whole path of a file.")
    places = _Places(task, session)

    path = _real(places.asked(text))
    # One answer for all of these, and for what isn't there at all: it says
    # nothing of what is.
    if not places.has(path) or _is_secret(path):
        raise Refused(f"{shown} can't be attached. {RULE if places.is_local else BOXED}")
    try:
        handle = _open(path)
    except OSError as error:
        raise Refused(f"There is no file {shown} that can be read.") from error
    try:
        about = os.fstat(handle)
        if not stat.S_ISREG(about.st_mode):
            raise Refused(f"{shown} isn't a file.")
        if about.st_nlink != 1:
            raise Refused(f"{shown} has a second name on the disk, which can be anything's. Make a copy of it and attach that.")
        with os.fdopen(handle, "rb", closefd=False) as file:
            data = file.read(most + 1)
    except OSError as error:
        raise Refused(f"{shown} can't be read.") from error
    finally:
        os.close(handle)
    if _KEY_TEXT.search(data) or _WIDE_KEY_TEXT.search(data):
        raise Refused(f"{shown} can't be attached: it has a private key in it.")
    return path.name, data
