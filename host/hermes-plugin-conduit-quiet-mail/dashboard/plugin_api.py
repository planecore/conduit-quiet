"""The app's side of the drafts: read one, save the person's own version, take
the turn to send it, keep that turn, and say how it ended. There is no route that sends, and
none that takes a password.
"""

from __future__ import annotations

import base64
import importlib.util
import logging
import sys
from pathlib import Path
from typing import Annotated, Any, Callable, Literal

from fastapi import APIRouter, HTTPException, Path as InPath, Query
from pydantic import BaseModel, Field, StringConstraints


def _load_drafts():
    """Hermes loads this file by itself, so its neighbour goes by its path."""
    name = "hermes_plugin_conduit_quiet_mail_drafts"
    spec = importlib.util.spec_from_file_location(name, Path(__file__).resolve().parents[1] / "drafts.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


drafts = _load_drafts()
router = APIRouter()
logger = logging.getLogger(__name__)

Device = Annotated[str, StringConstraints(pattern=r"^[0-9A-Za-z-]{8,64}$")]
Person = Annotated[str, StringConstraints(max_length=drafts.MOST_PERSON)]
# The chat the card is in, by the session ids the app knows it under.
Chat = Annotated[list[Annotated[str, StringConstraints(max_length=200)]], Query(min_length=1, max_length=50, alias="session")]
Draft = Annotated[str, InPath(max_length=100)]
Revision = Annotated[int, Query(ge=1, le=1 << 31)]


class Version(BaseModel):
    revision: int = Field(ge=1, le=1 << 31)


class Edit(Version):
    to: list[Person] = Field(max_length=drafts.MOST_PEOPLE)
    cc: list[Person] = Field(max_length=drafts.MOST_PEOPLE)
    bcc: list[Person] = Field(max_length=drafts.MOST_PEOPLE)
    subject: str = Field(max_length=drafts.MOST_SUBJECT)
    body: str = Field(max_length=drafts.MOST_BODY)
    attachments: list[int] = Field(max_length=drafts.MOST_FILES)


class Claim(Version):
    device: Device
    again: bool = False


class Renewal(BaseModel):
    device: Device
    last: bool = False


class Outcome(BaseModel):
    device: Device
    state: Literal["draft", "declined", "sent", "uncertain"]


def _answer(work: Callable[[], Any]) -> Any:
    try:
        return work()
    except drafts.Conflict as error:
        raise HTTPException(409, str(error)) from error
    except drafts.Elsewhere as error:
        raise HTTPException(403, str(error)) from error
    except drafts.Unsure as error:
        raise HTTPException(503, str(error)) from error
    except drafts.Gone as error:
        # Not 404, which is what Hermes says when the plugin isn't there.
        raise HTTPException(410, str(error)) from error
    except drafts.Refused as error:
        raise HTTPException(422, str(error)) from error
    except Exception as error:  # noqa: BLE001 - what went wrong is for Hermes' log
        logger.exception("An email draft couldn't be read or changed.")
        raise HTTPException(500, "That didn't work. Hermes' log has more.") from error


@router.get("/drafts")
def list_drafts(chat: Chat) -> dict[str, Any]:
    return _answer(lambda: {"drafts": [drafts.shown(one) for one in drafts.of_chat(chat)]})


@router.get("/drafts/{draft_id}")
def read_draft(draft_id: Draft, chat: Chat) -> dict[str, Any]:
    return _answer(lambda: {"draft": drafts.shown(drafts.get(draft_id, chat))})


@router.get("/drafts/{draft_id}/attachments/{index}")
def read_attachment(
    draft_id: Draft, chat: Chat, index: Annotated[int, InPath(ge=0, lt=drafts.MOST_FILES)], revision: Revision,
    offset: Annotated[int, Query(ge=0, le=drafts.MOST_BYTES)] = 0, length: Annotated[int, Query(ge=1, le=1 << 20)] = 1 << 20,
) -> dict[str, Any]:
    return _answer(lambda: {"data": base64.b64encode(drafts.read_file(draft_id, chat, index, revision, offset, length)).decode()})


@router.post("/drafts/{draft_id}/edit")
def edit_draft(draft_id: Draft, chat: Chat, edit: Edit) -> dict[str, Any]:
    given = edit.model_dump(include={"to", "cc", "bcc", "subject", "body"})
    return _answer(lambda: {"draft": drafts.shown(drafts.edit(draft_id, chat, edit.revision, given, edit.attachments))})


@router.post("/drafts/{draft_id}/claim")
def claim_draft(draft_id: Draft, chat: Chat, claim: Claim) -> dict[str, Any]:
    return _answer(lambda: {"draft": drafts.shown(drafts.claim(draft_id, chat, claim.revision, claim.device, claim.again))})


@router.post("/drafts/{draft_id}/renew")
def renew_claim(draft_id: Draft, chat: Chat, renewal: Renewal) -> dict[str, Any]:
    return _answer(lambda: {"draft": drafts.shown(drafts.renew(draft_id, chat, renewal.device, renewal.last))})


@router.post("/drafts/{draft_id}/outcome")
def settle_draft(draft_id: Draft, chat: Chat, outcome: Outcome) -> dict[str, Any]:
    return _answer(lambda: {"draft": drafts.shown(drafts.settle(draft_id, chat, outcome.state, outcome.device))})
