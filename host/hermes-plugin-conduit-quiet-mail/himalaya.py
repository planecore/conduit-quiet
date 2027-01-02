"""Turns the agent back when it is about to send with Himalaya, the mail
client it may read with, and points it to the draft tool.

This is a rail against a mistake, not a lock: it reads the command as written,
and a command can be written in many ways. What keeps the agent from sending
is not having a password that can (README, "What this can't stop").

Hermes asks it before every command, and a pattern that goes back over its
text can hold up all of Hermes. So everything here reads a command once from
front to back, however it is written, and what goes wrong lets it through.
"""

from __future__ import annotations

import logging
import re
from typing import Any, Iterator

logger = logging.getLogger(__name__)

MESSAGE = (
    "Not run: email is only sent by the person. Himalaya is for reading here. Draft it with quiet_mail_draft instead "
    "(with `reply` when it answers an email); they read it in the chat and send it themselves."
)

# What is read of a command. A long one is an email or a file, after its first lines.
MOST_READ = 20_000
# A shell in a shell in a script.
MOST_DEEP = 4

# What Himalaya sends with, or opens an email to send with.
_WRITES = {"send", "reply", "forward", "fwd", "write", "new", "compose", "mailto", "edit"}
_MESSAGES = {"message", "messages", "msg"}
# A template's `reply` and `write` print one; only `send` sends.
_TEMPLATES = {"template", "templates", "tpl"}
_OTHERS = {"envelope", "envelopes", "folder", "folders", "mailbox", "mailboxes", "flag", "flags", "attachment", "attachments", "account",
           "accounts", "list", "search", "read", "export", "save", "copy", "move", "delete", "completion", "manual", "help", "imap"}
# Options whose next word is theirs: an account can be called "write".
_VALUED = {"-a", "--account", "-c", "--config", "-o", "--output", "-f", "--folder", "-m", "--mailbox", "-s", "--page-size", "-p", "--page",
           "-w", "--max-width", "--color", "--log-level"}

_SHELLS = {"bash", "sh", "zsh", "dash", "ksh", "fish", "su"}
# These run what comes after them.
_CARRIERS = {"sudo", "doas", "env", "xargs", "nohup", "time", "timeout", "command", "exec", "builtin", "nice", "ionice", "stdbuf", "setsid",
             "watch", "ssh", "eval", "caffeinate", "flatpak-spawn"}
_KEYWORDS = {"if", "then", "elif", "else", "while", "until", "do", "!", "{"}
# And these are about it, when a carrier runs them.
_ABOUT = {"grep", "rg", "echo", "printf", "man", "which", "type", "cat", "git", "brew", "apt", "apt-get", "cargo", "npm", "pip", "ls"}

_HEREDOC = re.compile(r"""(?<!<)<<(?!<)-?[ \t]*(['"]?)(\w{1,80})\1""")
_ASSIGNED = re.compile(r"[A-Za-z_]\w*\+?=")
# ["himalaya", "message", "send"], as a script starts a program.
_LIST = re.compile(r"""["'](?:[^"'\s]*/)?himalaya["']\s*,(?P<rest>[^\])]*)""")
# run("himalaya message send", shell=True), up to where its text begins.
_CALL = re.compile(r"""\b(?:run|call|check_call|check_output|Popen|system|popen|getoutput|getstatusoutput|exec|execSync|spawn|terminal)"""
                   r"""\(\s*(?:command\s*=\s*)?[rf]{0,2}(?P<mark>["'])""")


def _name(word: str) -> str:
    return word.rsplit("/", 1)[-1].removesuffix(".exe")


def _without_notes(command: str) -> str:
    """Text a heredoc writes to a file is a note, whatever its lines begin
    with; what it hands to a shell or to Python is run."""
    kept: list[str] = []
    # The marks that end the notes this line began, and whether they are run.
    open_notes: list[str] = []
    runs = False
    for line in command.split("\n"):
        if open_notes:
            if line.strip() == open_notes[0]:
                open_notes.pop(0)
            elif runs:
                kept.append(line)
            continue
        open_notes = [found[2] for found in _HEREDOC.finditer(line)]
        if open_notes:
            before = line[:line.index("<<")]
            runs = any(_name(word) in _SHELLS | {"ssh"} or _name(word).startswith("python") for word in re.split(r"[\s|;&()]+", before))
            line = _HEREDOC.sub(" ", line)
        kept.append(line)
    return "\n".join(kept)


class _Part:
    """A line of shell on its way to be words: the command itself, or one
    inside it, as in $( ) or between backticks."""

    def __init__(self, ends: str) -> None:
        self.ends = ends
        self.depth = 0
        self.words: list[str] = []
        self.word: list[str] | None = None
        self.quote = ""

    def add(self, text: str) -> None:
        self.word = self.word or []
        self.word.append(text)

    def end_word(self) -> None:
        if self.word is not None:
            self.words.append("".join(self.word))
        self.word = None


def _commands(text: str) -> list[list[str]]:
    """Each command of a line of shell, as its words without their quotes."""
    found: list[list[str]] = []
    parts = [_Part("")]

    def end_command(part: _Part) -> None:
        part.end_word()
        if part.words:
            found.append(part.words)
        part.words = []

    index = 0
    while index < len(text):
        part, character = parts[-1], text[index]
        index += 1
        if part.quote == "'":
            if character == "'":
                part.quote = ""
            else:
                part.add(character)
        elif character == "`" and part.ends == "`" or character == ")" and part.ends == ")" and not part.quote and not part.depth:
            end_command(part)
            parts.pop()
        elif character == "`" or character == "$" and text[index:index + 1] == "(":
            index += character == "$"
            part.add("")
            parts.append(_Part("`" if character == "`" else ")"))
        elif character == "\\":
            following = text[index:index + 1]
            index += 1
            part.add(following if not part.quote or following in ('"', "\\", "$", "`") else "\\" + following)
        elif part.quote:
            if character == '"':
                part.quote = ""
            else:
                part.add(character)
        elif character in "'\"":
            part.quote = character
            part.add("")
        elif character == "#" and part.word is None:
            end = text.find("\n", index)
            index = len(text) if end < 0 else end
        elif character in ";&|()\n":
            part.depth += {"(": 1, ")": -1}.get(character, 0)
            end_command(part)
        elif character.isspace() or character in "<>":
            part.end_word()
        else:
            part.add(character)
    for part in parts:
        end_command(part)
    return found


def _writes(words: list[str]) -> bool:
    """Whether Himalaya, run with these, sends or opens an email to send."""
    if "--help" in words or "-h" in words:
        return False
    names: list[str] = []
    skips = False
    for word in words:
        if skips or word.startswith("-"):
            skips = not skips and word in _VALUED
        else:
            names.append(word)
    for index, name in enumerate(names):
        verb = names[index + 1] if index + 1 < len(names) else ""
        if name in _MESSAGES:
            return verb in _WRITES
        if name in _TEMPLATES:
            return verb == "send"
        if name in _WRITES:
            return True
        if name in _OTHERS:
            return False
    return False


def _runs(words: list[str], names: set[str], depth: int) -> bool:
    index, is_first = 0, True
    while index < len(words):
        word = words[index]
        if word in _KEYWORDS or _ASSIGNED.match(word):
            index += 1
            continue
        program = _name(word)
        if program == "himalaya" or word in names:
            return _writes(words[index + 1:])
        if program not in _SHELLS | _CARRIERS:
            return False
        # What it is given to run as one word. All of them are seen from the
        # first program on.
        if is_first and any(" " in one and "himalaya" in one and sends(one, depth + 1) for one in words[index + 1:]):
            return True
        if program not in _CARRIERS:
            return False
        is_first = False
        index += 1
        while index < len(words):
            word = words[index]
            if _name(word) == "himalaya" or word in names or _name(word) in _SHELLS:
                break
            if _name(word) in _ABOUT:
                return False
            index += 1
    return False


def _called(text: str) -> Iterator[str]:
    """The text each call in a script runs."""
    end = 0
    for found in _CALL.finditer(text):
        if found.start() < end:
            continue
        start = end = found.end()
        while end < len(text) and text[end] != found["mark"]:
            end += 2 if text[end] == "\\" else 1
        yield text[start:end]


def sends(command: str, depth: int = 0, is_shell: bool = True) -> bool:
    """Whether it has Himalaya send, or open an email to send."""
    if depth > MOST_DEEP:
        return False
    command = _without_notes(command.replace("\\\r\n", " ").replace("\\\n", " "))
    for found in _LIST.finditer(command):
        if _writes([word for word in re.split(r"[\s,\"']+", found["rest"]) if word]):
            return True
    if any("himalaya" in text and sends(text, depth + 1) for text in _called(command)):
        return True
    if not is_shell:
        return False
    found = _commands(command)
    # h=himalaya; $h message send
    named = [word.split("=", 1)[0].removesuffix("+") for words in found for word in words if _ASSIGNED.match(word) and _name(word.split("=", 1)[1]) == "himalaya"]
    names = {shape for name in named for shape in (f"${name}", f"${{{name}}}")}
    return any(_runs(words, names, depth) for words in found)


def before_tool(tool_name: str = "", args: Any = None, **_: Any) -> dict[str, str] | None:
    try:
        for key in ("command", "code"):
            text = args.get(key) if isinstance(args, dict) else None
            if isinstance(text, str) and "himalaya" in text[:MOST_READ] and sends(text[:MOST_READ], is_shell=key == "command"):
                return {"action": "block", "message": MESSAGE}
    except Exception:  # noqa: BLE001 - Hermes takes an error here for a No to the command
        logger.warning("A command could not be read, so it was let through.", exc_info=True)
    return None
