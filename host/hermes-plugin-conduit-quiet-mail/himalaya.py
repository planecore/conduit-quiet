"""Turns the agent back when it is about to send with Himalaya, the mail
client it may read with, and points it to the draft tool.

This is a rail against a mistake, not a lock: it reads the command as written,
and a command can be written in many ways. What keeps the agent from sending
is not having a password that can (README, "What this can't stop").
"""

from __future__ import annotations

import re
from typing import Any

MESSAGE = (
    "Not run: email is only sent by the person. Himalaya is for reading here. Draft it with quiet_mail_draft instead "
    "(with `reply` when it answers an email); they read it in the chat and send it themselves."
)

_COMMAND = re.compile(
    r"""(?:^|[\n;|&(`]|\$\(|\b(?:sudo|env|xargs|nohup|time|timeout\s+\S+|then|do|else)\s)   # where a command can start
        \s*(?:\w+=\S*\s+)*(?:[^\s;|&"']*/)?himalaya(?:\.exe)?(?P<rest>(?:\s[^\n;|&]*)?)""",
    re.VERBOSE,
)
# ["himalaya", "message", "send"], as a script starts a program.
_LIST = re.compile(r"""["'](?:[^"'\s]*/)?himalaya["']\s*,(?P<rest>[^\])]*)""")
_READS = {"envelope", "envelopes", "folder", "folders", "mailbox", "mailboxes", "flag", "flags", "attachment", "attachments",
          "account", "accounts", "list", "search", "read", "export", "completion", "manual", "imap"}
_WRITES = {"send", "reply", "forward", "write", "compose"}
_TEMPLATES = {"template", "templates", "tpl"}


def sends(command: str) -> bool:
    """Whether it has Himalaya send, or open an email to send."""
    for found in [*_COMMAND.finditer(command), *_LIST.finditer(command)]:
        words = [word.strip("\"',") for word in re.split(r"[\s,]+", found["rest"])]
        template = False
        for word in words:
            if word in _READS:
                break
            if word in _TEMPLATES:
                template = True
            # A template's `reply` and `write` print one; only `send` sends.
            elif word == "send" or word in _WRITES and not template:
                return True
    return False


def before_tool(tool_name: str = "", args: Any = None, **_: Any) -> dict[str, str] | None:
    if not isinstance(args, dict):
        return None
    for key in ("command", "code"):
        text = args.get(key)
        if isinstance(text, str) and "himalaya" in text and sends(text):
            return {"action": "block", "message": MESSAGE}
    return None
