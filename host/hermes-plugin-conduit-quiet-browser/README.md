# hermes-plugin-conduit-quiet-browser

A small Hermes plugin for Conduit Quiet. Without it the app still shows and
controls the browser, as a whole desktop page with a keyboard button.

It adds two routes under `/api/plugins/hermes-plugin-conduit-quiet-browser/`, behind Hermes' own
sign-in, both for the tabs of the chat they name:

- `POST viewport` gives the page the size of the phone's screen.
- `POST typing` says whether a text field is selected, so the app can open its
  keyboard: yes, no or unknown, never what is in it.

Camofox's port (9377) stays closed to the network. The app can't send a script
or an address through the plugin.

## Install

In the app, open the agent's browser and tap "Fit to screen". Or on the Hermes
host:

    hermes plugins install planecore/hermes-plugin-conduit-quiet-browser --enable

It was called `quiet_browser` before. The app works with either one; to move,
install this one and then:

    hermes plugins remove quiet_browser

Hermes keeps plugins per profile, so do it in each one that has its own.
It reads `CAMOFOX_URL` and the rest of Camofox's settings from where
Hermes already keeps them. Camofox needs v1.19 or later.

## Test

    python3 -m unittest discover -s tests

(needs `fastapi` and `httpx`)
