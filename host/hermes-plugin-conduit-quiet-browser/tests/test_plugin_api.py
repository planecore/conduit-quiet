"""The route against a made-up Camofox, with stand-ins for Hermes' modules."""

import importlib.util
import json
import sys
import threading
import types
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from fastapi import FastAPI
from fastapi.testclient import TestClient

SECRETS, CAMOFOX = {}, {}


def _module(name, **values):
    module = types.ModuleType(name)
    module.__dict__.update(values)
    sys.modules[name] = module


_module("agent")
_module("agent.secret_scope", get_secret=lambda name, default=None: SECRETS.get(name, default))
_module("hermes_cli")
_module("hermes_cli.config", read_raw_config=lambda: CAMOFOX,
        cfg_get=lambda config, *keys, default=None: config or default)
_module("hermes_constants", get_hermes_home=lambda: Path("/home/sample/.hermes"))

_spec = importlib.util.spec_from_file_location(
    "quiet_browser_api", Path(__file__).parents[1] / "dashboard" / "plugin_api.py")
api = importlib.util.module_from_spec(_spec)
sys.modules["quiet_browser_api"] = api
_spec.loader.exec_module(api)


class Camofox(BaseHTTPRequestHandler):
    tabs, sizes, keys, refusal = {}, [], [], None
    scripts, result = [], None

    def _answer(self, status, body):
        self.send_response(status)
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def do_GET(self):
        user = parse_qs(urlsplit(self.path).query)["userId"][0]
        self._answer(200, {"tabs": self.tabs.get(user, [])})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        Camofox.keys.append(self.headers.get("Authorization"))
        if self.path.endswith("/evaluate"):
            Camofox.scripts.append((self.path, body["expression"]))
            return self._answer(200, {"ok": True, "result": self.result})
        if self.refusal:
            return self._answer(self.refusal, {"error": "no"})
        Camofox.sizes.append((self.path, body["userId"], body["width"], body["height"]))
        self._answer(200, {"ok": True})

    def log_message(self, *_):
        pass


class ViewportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = HTTPServer(("127.0.0.1", 0), Camofox)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        app = FastAPI()
        app.include_router(api.router)
        cls.client = TestClient(app)

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self):
        SECRETS.clear()
        CAMOFOX.clear()
        SECRETS["CAMOFOX_URL"] = f"http://127.0.0.1:{self.server.server_port}/"
        Camofox.tabs, Camofox.sizes, Camofox.keys, Camofox.refusal = {}, [], [], None

    def send(self, *chats, width=390, height=700):
        return self.client.post("/viewport", json={"session_ids": list(chats), "width": width, "height": height})

    def test_only_the_chats_own_tabs_change(self):
        SECRETS["CAMOFOX_USER_ID"], SECRETS["CAMOFOX_API_KEY"] = "sample", "key"
        Camofox.tabs = {"sample": [
            {"tabId": "a", "listItemId": "task_chat-one"},
            {"tabId": "b", "listItemId": "task_chat-two"},
            {"tabId": "c/d", "listItemId": "task_chat-one"},
        ]}
        self.assertEqual(self.send("chat-one").json(), {"ok": True, "tabs": 2, "width": 390, "height": 700})
        self.assertEqual(Camofox.sizes, [
            ("/tabs/a/viewport", "sample", 390, 700), ("/tabs/c%2Fd/viewport", "sample", 390, 700)])
        self.assertEqual(set(Camofox.keys), {"Bearer key"})

    def test_a_chat_with_no_page_changes_nothing(self):
        SECRETS["CAMOFOX_USER_ID"] = "sample"
        Camofox.tabs = {"sample": [{"tabId": "b", "listItemId": "task_chat-two"}]}
        self.assertEqual(self.send("chat-one").status_code, 409)
        self.assertEqual(Camofox.sizes, [])

    def test_an_old_camofox_and_one_that_is_down(self):
        SECRETS["CAMOFOX_USER_ID"] = "sample"
        Camofox.tabs = {"sample": [{"tabId": "a", "listItemId": "task_chat-one"}]}
        for status, answer in ((501, 501), (500, 501), (404, 409)):
            Camofox.refusal = status
            self.assertEqual(self.send("chat-one").status_code, answer)
        SECRETS["CAMOFOX_URL"] = "http://127.0.0.1:1"
        self.assertEqual(self.send("chat-one").status_code, 502)
        del SECRETS["CAMOFOX_URL"]
        self.assertEqual(self.send("chat-one").status_code, 501)

    def test_typing_is_yes_no_or_unknown_and_never_the_apps_own_script(self):
        SECRETS["CAMOFOX_USER_ID"] = "sample"
        self.assertEqual(self.client.post("/typing", json={"session_ids": ["chat-one"]}).status_code, 409)
        Camofox.tabs = {"sample": [{"tabId": t, "listItemId": "task_chat-one"} for t in ("old", "new")]}
        for result, typing in ((True, True), (False, False), (None, None), ("a password", None)):
            Camofox.result = result
            answer = self.client.post("/typing", json={"session_ids": ["chat-one"], "expression": "1"})
            self.assertEqual(answer.json(), {"typing": typing})
        self.assertEqual(set(Camofox.scripts), {("/tabs/new/evaluate", api._TYPING)})

    def test_sizes_camofox_would_refuse_never_reach_it(self):
        for width, height in ((99, 700), (390, 4001)):
            self.assertEqual(self.send("chat-one", width=width, height=height).status_code, 422)
        self.assertEqual(self.send().status_code, 422)

    def test_names_are_the_ones_hermes_gives(self):
        self.assertEqual(list(api.identities(["chat-one"])), [("hermes_cc29fd1bba", "task_chat-one")])
        CAMOFOX["managed_persistence"] = True
        self.assertEqual(list(api.identities(["chat-one"])), [("hermes_059b343694", "task_c823df9a809f5253")])


if __name__ == "__main__":
    unittest.main()
