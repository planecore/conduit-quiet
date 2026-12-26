"""What the Conduit Quiet app needs from a chat's browser page.

``/viewport`` gives it the phone's size; ``/typing`` says whether a text field
is selected, yes or no and nothing of what is in it. Camofox's own API (port
9377) stays on the host: the app names a chat, never a tab, a user, an address
or a script.
"""

from __future__ import annotations

import json
import uuid
from typing import Annotated, Any, Iterator
from urllib.error import HTTPError
from urllib.parse import quote, urlencode
from urllib.request import ProxyHandler, Request, build_opener

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field, StringConstraints

from agent.secret_scope import get_secret
from hermes_cli.config import cfg_get, read_raw_config
from hermes_constants import get_hermes_home

router = APIRouter()
_open = build_opener(ProxyHandler({})).open

SessionID = Annotated[str, StringConstraints(min_length=1, max_length=200)]


class Chat(BaseModel):
    session_ids: list[SessionID] = Field(min_length=1, max_length=4)


class Size(Chat):
    width: int = Field(ge=100, le=4000)
    height: int = Field(ge=100, le=4000)


def _setting(env: str, config: dict[str, Any], key: str) -> str:
    return (get_secret(env, "") or "").strip() or str(config.get(key) or "").strip()


def identities(session_ids: list[str]) -> Iterator[tuple[str, str]]:
    """Camofox's user and tab group for each chat, as Hermes' camofox plugin
    names them (``get_session`` in its camofox_client.py)."""
    config = cfg_get(read_raw_config(), "browser", "camofox", default={})
    config = config if isinstance(config, dict) else {}
    root = get_hermes_home() / "browser_auth" / "camofox"

    def digest(kind: str, *parts: str) -> str:
        return uuid.uuid5(uuid.NAMESPACE_URL, ":".join([f"camofox-{kind}", str(root), *parts])).hex

    shared = _setting("CAMOFOX_USER_ID", config, "user_id")
    for chat in session_ids:
        if shared:
            yield shared, _setting("CAMOFOX_SESSION_KEY", config, "session_key") or f"task_{chat[:16]}"
        elif config.get("managed_persistence"):
            yield f"hermes_{digest('user')[:10]}", f"task_{digest('session', chat)[:16]}"
        else:
            yield f"hermes_{digest('task', chat)[:10]}", f"task_{chat[:16]}"


def _camofox(path: str, body: dict[str, Any] | None = None) -> dict[str, Any]:
    base = (get_secret("CAMOFOX_URL", "") or "").strip().rstrip("/")
    if not base.startswith(("http://", "https://")):
        raise HTTPException(501, "This agent has no Camofox browser")
    headers = {"Content-Type": "application/json"}
    if key := (get_secret("CAMOFOX_API_KEY", "") or "").strip():
        headers["Authorization"] = f"Bearer {key}"
    request = Request(base + path, headers=headers, data=None if body is None else json.dumps(body).encode())
    with _open(request, timeout=10) as answer:
        data = json.load(answer)
    return data if isinstance(data, dict) else {}


def _tabs(chat: Chat) -> Iterator[tuple[str, str]]:
    """Each user and the path of each of the chat's tabs, the newest last."""
    for user, group in dict.fromkeys(identities(chat.session_ids)):
        tabs = _camofox("/tabs?" + urlencode({"userId": user})).get("tabs") or []
        for tab in [t for t in tabs if isinstance(t, dict) and t.get("listItemId") == group][-8:]:
            yield user, f"/tabs/{quote(str(tab.get('tabId')), safe='')}"


@router.post("/viewport")
def set_viewport(size: Size) -> dict[str, Any]:
    changed, refused = 0, False
    try:
        # Camofox doesn't say which one is in front, so all of the chat's.
        for user, tab in _tabs(size):
            try:
                _camofox(tab + "/viewport", {"userId": user, "width": size.width, "height": size.height})
                changed += 1
            except HTTPError as error:
                # 404: it closed meanwhile. 501, or 500 before v1.19: this build can't.
                refused = refused or error.code != 404
    except (OSError, ValueError) as error:
        raise HTTPException(502, "Camofox didn't answer") from error
    if changed:
        return {"ok": True, "tabs": changed, "width": size.width, "height": size.height}
    if refused:
        raise HTTPException(501, "This Camofox can't change the page's size")
    raise HTTPException(409, "This chat has no page open")


# True or false, or null where the page can't tell: a field in another site's frame.
_TYPING = """(() => {
  let at = document.activeElement;
  for (;;) {
    if (at?.shadowRoot?.activeElement) at = at.shadowRoot.activeElement;
    else if (at?.tagName === 'IFRAME' || at?.tagName === 'FRAME') {
      let inside = null;
      try { inside = at.contentDocument?.activeElement; } catch {}
      if (!inside) return null;
      at = inside;
    } else break;
  }
  if (!at || at.disabled || at.readOnly) return false;
  if (at.isContentEditable || at.tagName === 'TEXTAREA') return true;
  const others = ['button', 'checkbox', 'color', 'file', 'hidden', 'image', 'radio', 'range', 'reset', 'submit'];
  return at.tagName === 'INPUT' && !others.includes(at.type);
})()"""


@router.post("/typing")
def is_typing(chat: Chat) -> dict[str, Any]:
    try:
        tabs = list(_tabs(chat))
        if not tabs:
            raise HTTPException(409, "This chat has no page open")
        user, tab = tabs[-1]
        answer = _camofox(tab + "/evaluate", {"userId": user, "expression": _TYPING, "timeoutMs": 2000}).get("result")
    except (OSError, ValueError) as error:
        raise HTTPException(502, "Camofox didn't answer") from error
    return {"typing": answer if isinstance(answer, bool) else None}
