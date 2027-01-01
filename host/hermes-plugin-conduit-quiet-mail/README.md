# hermes-plugin-conduit-quiet-mail

A small Hermes plugin for Conduit Quiet. With it the agent can draft an email;
only the person can send it.

The agent gets one tool, `quiet_mail_draft`. It saves a draft, changes one, or
says how one stands. The app shows the draft as a card in the chat with every
recipient and every word. On Send the app itself signs in to the person's mail
server and sends what it showed.

This plugin has no password, no mail server and no way to send. An agent that
was talked into something, even one with a shell on this computer, can put a
draft in front of the person and nothing more. Without the plugin the app
works as before, without email cards.

Its routes, under `/api/plugins/hermes-plugin-conduit-quiet-mail/` behind
Hermes' own sign-in:

- `GET drafts/{id}` and `GET drafts?session=…` read drafts.
- `GET drafts/{id}/attachments/{n}?revision=…` reads a file that goes with one.
- `POST drafts/{id}/edit` saves the person's own version.
- `POST drafts/{id}/claim` gives one device the turn to send one version; any
  other gets a 409.
- `POST drafts/{id}/outcome` says how it ended: `sent`, `uncertain`,
  `declined`, or `draft` when nothing was sent.

Drafts and copies of their files are in `quiet-mail/` in the profile's Hermes
home, readable by its user only, for 90 days after their last change.

## Install

On the Hermes host:

    hermes plugins install planecore/hermes-plugin-conduit-quiet-mail --enable

then restart Hermes, so the agent gets the tool in its next chat. Hermes keeps
plugins per profile, so do it in each one that has its own. Then in the app:
Settings, Mail.

If the agent has another way to send email (a skill, an MCP server, a command
line mail client), turn that off: this plugin can't stop it from using it.

## Test

    python3 -m unittest discover -s tests

(needs `fastapi` and `httpx`)
