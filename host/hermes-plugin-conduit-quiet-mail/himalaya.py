"""Turns the agent back when it is about to send with Himalaya, the mail
client it may read with, and points it to the draft tool.

This is a rail against a mistake, not a lock: it reads the command as written,
and a command can be written in many ways. What keeps the agent from sending
is not having a password that can (README, "What this can't stop").
"""

from __future__ import annotations

import re
from typing import Any, Iterator

MESSAGE = (
    "Not run: email is only sent by the person. Himalaya is for reading here. Draft it with quiet_mail_draft instead "
    "(with `reply` when it answers an email); they read it in the chat and send it themselves."
)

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

_HEREDOC = re.compile(r"<<-?\s*(['\"]?)(\w+)\1([^\n]*)\n(.*?)(?:\n\s*\2[ \t]*(?=\n|$)|\Z)", re.DOTALL)
_ASSIGNED = re.compile(r"[A-Za-z_]\w*\+?=")
# ["himalaya", "message", "send"], as a script starts a program.
_LIST = re.compile(r"""["'](?:[^"'\s]*/)?himalaya["']\s*,(?P<rest>[^\])]*)""")
# run("himalaya message send", shell=True)
_CALL = re.compile(r"""\b(?:run|call|check_call|check_output|Popen|system|popen|getoutput|getstatusoutput|exec|execSync|spawn|terminal)"""
                   r"""\(\s*(?:command\s*=\s*)?[rf]{0,2}(?P<mark>["'])(?P<text>(?:\\.|(?!(?P=mark)).)*)(?P=mark)""", re.DOTALL)


def _name(word: str) -> str:
    return re.sub(r"\.exe$", "", word.rsplit("/", 1)[-1])


def _without_notes(command: str) -> str:
    """Text a heredoc writes to a file is a note, whatever its lines begin
    with; what it hands to a shell or to Python is run."""
    def keep(found: re.Match[str]) -> str:
        line = command[command.rfind("\n", 0, found.start()) + 1:found.start()]
        runs = any(_name(word) in _SHELLS | {"ssh"} or _name(word).startswith("python") for word in re.split(r"[\s|;&()]+", line))
        return f" {found[3]}\n{found[4]}\n" if runs else f" {found[3]}\n"
    return _HEREDOC.sub(keep, command)


def _closing(text: str, start: int) -> int:
    depth = 1
    for index in range(start, len(text)):
        depth += {"(": 1, ")": -1}.get(text[index], 0)
        if depth == 0:
            return index
    return len(text)


def _commands(text: str) -> Iterator[list[str]]:
    """Each command of a line of shell, as its words without their quotes."""
    words: list[str] = []
    word: str | None = None
    quote = ""
    index = 0
    while index < len(text):
        character = text[index]
        if quote != "'" and (text.startswith("$(", index) or character == "`"):
            start = index + (2 if character == "$" else 1)
            end = _closing(text, start) if character == "$" else (text.find("`", start) if "`" in text[start:] else len(text))
            yield from _commands(text[start:end])
            word = word or ""
            index = end + 1
            continue
        if quote:
            if character == quote:
                quote = ""
            elif character == "\\" and quote == '"' and text[index + 1:index + 2] in ('"', "\\", "$", "`"):
                index += 1
                word = (word or "") + text[index]
            else:
                word = (word or "") + character
        elif character in "'\"":
            quote = character
            word = word or ""
        elif character == "\\":
            index += 1
            word = (word or "") + text[index:index + 1]
        elif character == "#" and word is None:
            end = text.find("\n", index)
            index = len(text) if end < 0 else end
            continue
        elif character in ";&|()\n":
            if word is not None:
                words.append(word)
            if words:
                yield words
            words, word = [], None
        elif character.isspace() or character in "<>":
            if word is not None:
                words.append(word)
            word = None
        else:
            word = (word or "") + character
        index += 1
    if word is not None:
        words.append(word)
    if words:
        yield words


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
    words = list(words)
    while words and (words[0] in _KEYWORDS or _ASSIGNED.match(words[0])):
        words.pop(0)
    if not words:
        return False
    program = _name(words[0])
    if program == "himalaya" or words[0] in names:
        return _writes(words[1:])
    if program in _SHELLS | _CARRIERS:
        if any(" " in word and "himalaya" in word and sends(word, depth + 1) for word in words[1:]):
            return True
    if program in _CARRIERS:
        for index, word in enumerate(words[1:], 1):
            if _name(word) == "himalaya" or word in names or _name(word) in _SHELLS:
                return _runs(words[index:], names, depth)
            if _name(word) in _ABOUT:
                return False
    return False


def sends(command: str, depth: int = 0, is_shell: bool = True) -> bool:
    """Whether it has Himalaya send, or open an email to send."""
    if depth > 4:
        return False
    command = _without_notes(re.sub(r"\\\r?\n", " ", command))
    for found in _LIST.finditer(command):
        if _writes([word for word in re.split(r"[\s,\"']+", found["rest"]) if word]):
            return True
    for found in _CALL.finditer(command):
        if "himalaya" in found["text"] and sends(found["text"], depth + 1):
            return True
    if not is_shell:
        return False
    found = [*_commands(command)]
    # h=himalaya; $h message send
    named = [word.split("=", 1)[0] for words in found for word in words if _ASSIGNED.match(word) and _name(word.split("=", 1)[1]) == "himalaya"]
    names = {shape for name in named for shape in (f"${name}", f"${{{name}}}")}
    return any(_runs(words, names, depth) for words in found)


def before_tool(tool_name: str = "", args: Any = None, **_: Any) -> dict[str, str] | None:
    if not isinstance(args, dict):
        return None
    for key in ("command", "code"):
        text = args.get(key)
        if isinstance(text, str) and "himalaya" in text and sends(text, is_shell=key == "command"):
            return {"action": "block", "message": MESSAGE}
    return None
