# hermes-plugin-conduit-quiet-mail

A small Hermes plugin for Conduit Quiet. With it the agent can draft an email;
only the person can send it.

The agent gets one tool, `quiet_mail_draft`. It saves a draft, changes one, or
says how one stands. The app shows the draft as a card in the chat with every
recipient and every word. On Send the app itself signs in to the person's mail
server and sends what it showed.

This plugin has no password, no mail server and no way to send. Without it the
app works as before, without email cards. What it can't stop is under "What
this can't stop": read that if the agent can also read the mailbox.

## With Himalaya

Reading stays with Himalaya, Hermes' mail client, where it is set up. The
agent reads an email with it, then drafts the answer here:

- It fills in `reply` from that email: its Message-ID and References, so the
  answer joins the same conversation, and who wrote it, to whom, when and
  what. The card shows that beside the draft, with the quote folded. The quote
  isn't sent.
- `reply.all` says whether the answer goes to everyone on it or only to who
  wrote it. The agent has to say which.
- The app warns when an answer goes to someone who wasn't on that email, or
  to another address than the sender's.
- The tool tells the agent to read with `himalaya message read --preview`.
  Without `--preview` Himalaya marks the email as read.

The tool also tells the agent never to run `himalaya message send`, `reply`,
`forward`, `write` or `template send`, and a `pre_tool_call` hook turns those
commands back with a pointer to the draft tool. That is a rail against a
mistake. It is not security: a command can be written in many ways.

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

Hermes installs plugins from a git repository, and this one has none of its
own yet. Until it has, copy this folder. On the Hermes host:

    cp -R hermes-plugin-conduit-quiet-mail ~/.hermes/plugins/
    hermes plugins enable hermes-plugin-conduit-quiet-mail
    hermes gateway restart

Then restart the dashboard (`hermes dashboard`, or its service) as well. The
gateway gives the agent the tool in its next chat; the dashboard has the
routes the app reads the drafts from, and takes new ones in only at its start.
Without the second restart the agent can draft, and the app says the plugin
isn't there.

Hermes keeps plugins per profile, so do it in each one that has its own
(`~/.hermes/profiles/<name>/plugins/`). Then in the app: Settings, Mail.

Once it is published, `hermes plugins install <its repository> --enable` takes
the place of the first two lines, and the app's `QuietHostPlugin.mail` has one
constant to turn on, after which Settings offers to install it.

## Files

A file that goes with an email is copied when the agent drafts it, so what the
person opened is what goes. The link to a file is followed first, and the card
shows the real file's name. What Hermes' own file tools refuse to read (its
credential stores, any `.env`) can't be attached, under no name. An agent with
a shell can still copy such a file somewhere else and attach the copy: the
card shows each file's type, and opens it, before Send.

If the agent has another way to send email (Hermes' email gateway, an MCP
server, a command line mail client), turn that off.

## What this can't stop

The password the app sends with is on the person's device and never here. But
an iCloud app-specific password isn't limited to reading: the same one signs
in to IMAP and to SMTP. If Himalaya's configuration holds one, or a command
that prints one, then anything with a shell as that user can send with it, or
take it elsewhere, however read-only Himalaya is set up to be. It can also
change and delete mail.

Ways to close that, best first. None of them was tried with this plugin:

1. **A mirror of the mailbox, made by another user.** A service under its own
   user holds the password and copies mail down every few minutes, one way
   (isync's `mbsync` with `Sync Pull`, for example), into a Maildir. Himalaya
   reads that (`backend.type = "maildir"`) and has no password at all. It
   costs disk for the mail, a few minutes' delay and one service to keep
   running. What the agent marks, moves or deletes never reaches the mailbox.
   **This is the one to take**, with two things to get right:
   - `mbsync` makes its folders 0700 and its emails 0600, so the agent's user
     can't read them. Make a group of the two users, and after each sync have
     the same service open the modes again: `chgrp -R`, then `chmod -R
     g+rX,o-rwx`. **Never run `mbsync` as the agent's user** to get around
     this: that hands it the password.
   - The agent can only read there, so it reads with `himalaya message read
     --preview`. Without `--preview` Himalaya marks the email as read, which in
     a Maildir renames a file, and the command likely fails. `himalaya message
     export` and `himalaya attachment download` mark it too and have no such
     option. If the agent needs those, let the service make a second copy after
     each sync (`rsync -a --delete`) that the group may also write to, and
     point Himalaya at that one.
2. **A read-only IMAP proxy, run by another user.** It holds the password and
   offers the agent a mailbox of its own that can only be read (Dovecot can, with
   `imapc` and its ACL plugin). Mail is live and nothing is copied, for more to
   set up and to keep right: a mistake in its rules gives back what it took.
3. **No way out to mail servers.** Block ports 25, 465 and 587 for the agent's
   user or container (nftables' `meta skuid`, a container's network rules, pf's
   `user`). A few lines, if the agent has no root. It stops sending from this
   computer. It doesn't stop the password from being read and used from
   somewhere else, so it goes with 1 or 2 rather than in their place.
4. **The hook in this plugin**, and Himalaya's own configuration without
   `message.send`. Free, and only against mistakes. The hook reads the command
   as it is written: a script in a file, or a command put together on the way,
   gets past it.

Whichever it is, make the app its own app-specific password at
account.apple.com, not the one Himalaya uses. Either can then be revoked
alone, and a password that leaks says where it leaked from. If the agent's
user can read Himalaya's password today, make a new one for the mirror when
you set it up, and revoke the old.

Email is also how someone else talks to the agent: a letter can tell it to
write to a stranger or to attach a file. Nothing goes out without the person,
so what is left is a draft that looks right and isn't. That is what the card's
warnings are for: an address never written to, a name that says another
address, an answer to someone who wasn't asked.

## Test

    python3 -m unittest discover -s tests

(needs `fastapi` and `httpx`)
