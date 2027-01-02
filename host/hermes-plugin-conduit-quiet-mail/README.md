# hermes-plugin-conduit-quiet-mail

A small [Hermes](https://github.com/NousResearch/hermes-agent) plugin for
[Conduit Quiet](https://github.com/planecore/conduit-quiet). With it the agent
can draft an email; only the person can send it.

The agent gets one tool, `quiet_mail_draft`. It saves a draft, changes one, or
says how one stands. The app shows the draft as a card in the chat with every
recipient and every word. On Send the app itself signs in to the person's mail
server and sends what it showed.

Characters that don't show can't come along: text can be hidden in them. This
plugin takes them out, the app does so again with the same rule, and the card
says how many there were. What a language or an emoji needs stays. Letters that
look like others stay too: no rule can tell those from writing.

This plugin has no password, no mail server and no way to send. Without it the
app works as before, without email cards. What it can't stop is under "What
this can't stop": read that if the agent can also read the mailbox.

## With Himalaya

Reading stays with Himalaya, Hermes' mail client, where it is set up. The
agent reads an email with it, then drafts the answer here:

- It fills in `reply` from that email: its Message-ID, and who wrote it, to
  whom, when and what. The card shows that beside the draft, with the quote
  folded. Only the Message-ID is sent along, so that the answer joins the same
  conversation, and the card shows it with the quote.
- `reply.all` says whether the answer goes to everyone on it or only to who
  wrote it. The agent has to say which.
- The app warns when an answer goes to someone who wasn't on that email, or
  to another address than the sender's.
- The tool tells the agent to read with `himalaya message read --preview`.
  Without `--preview` Himalaya marks the email as read.

The tool also tells the agent to send email with no mail client, script,
website or other tool. A `pre_tool_call` hook turns `himalaya message send`,
`reply`, `forward`, `write` and `template send` back, with a pointer to the
draft tool. That is a rail against a mistake. It is not security: a command can
be written in many ways. The hook reads the first 20,000 characters of a
command, and one it can't make out goes through, so it never keeps the agent
from its work.

Its routes, under `/api/plugins/hermes-plugin-conduit-quiet-mail/` behind
Hermes' own sign-in:

- `GET drafts/{id}` and `GET drafts` read drafts.
- `GET drafts/{id}/attachments/{n}?revision=…` reads a file that goes with one.
- `POST drafts/{id}/edit` saves the person's own version.
- `POST drafts/{id}/claim` gives one device the turn to send one version; any
  other gets a 409.
- `POST drafts/{id}/renew` keeps the turn while that device works. With `last`
  it asks to send the last line, before which nothing was sent.
- `POST drafts/{id}/outcome` says how it ended: `sent`, `uncertain`,
  `declined`, or `draft` when nothing was sent. `sent` is taken only from a
  device that asked for the last line, or of a draft that may have been sent.

Each takes `?session=…`, once for every session id the open chat has. A draft
that is no longer kept is a 410, what doesn't fit is a 422, and a store that is
busy is a 503.

## A draft is its chat's

The agent and the app reach a draft only from the chat it was begun in, in the
same bot. From any other the tool says that it is another chat's and how it
stands (waiting, sent), and a route answers 403. Neither shows a word of it.

These count as the same chat: one that Hermes compacted or that was opened
again, under its new session id, and a side task (a subagent) with the chat
that started it. The card then says that the draft was begun there. A branch
and a chat that was started over are chats of their own. Hermes' own session
store says which is which; if it can't be read the answer is 503, not a guess.

A draft Hermes gave no session for can be read and sent in the app by whoever
has its id, and the card says that its chat isn't known.

This keeps one chat's agent from reading another chat's draft by mistake or
because an email told it to. It isn't a wall: an agent with a shell, or with
Hermes' search over sessions, can read what Hermes' user can.

## One turn to send

The device that sends says so every 30 seconds. Silent for ten minutes, its
turn is over: the draft waits again if the device never asked for the last
line, and "may have been sent" if it did. A device needs a fresh yes for the
last line, no older than a minute by a clock that runs while it sleeps, so one
that wakes after its turn went to another sends nothing. The ten minutes are
counted by the host alone, and by the shorter of two clocks, so setting a
clock takes nobody's turn.

## Install

A plugin is a program. This one runs inside Hermes, as Hermes' user, with all
that user may do: read every chat, every setting and every sign-in. Installing
or updating it runs what is in this repository on that day, so install one
commit that you or someone you trust has read, and not whatever is the newest.

In the app, open Settings > Mail and tap "Add the mail plugin to your Hermes".
It installs the one commit that version of the app was made with. Or on the
Hermes host, with all 40 characters of a commit:

    hermes plugins install planecore/hermes-plugin-conduit-quiet-mail --ref <commit> --enable

Settings > Mail shows that line with the commit filled in. Each release's is
also in what this says:

    git ls-remote --tags https://github.com/planecore/hermes-plugin-conduit-quiet-mail

Either way, then restart the gateway (`hermes gateway restart`) and the
dashboard (`hermes dashboard`, or its service). The gateway gives the agent the
tool in its next chat; the dashboard has the routes the app reads the drafts
from, and takes new ones in only at its start.

**For a bot with a profile of its own** (`work` below) it has to be in two
places, and on in both. The bot's gateway loads plugins from that profile
alone. The dashboard, one for all the profiles, looks in Hermes' main folder:

    hermes -p default plugins install planecore/hermes-plugin-conduit-quiet-mail --ref <commit> --enable
    hermes -p work plugins install planecore/hermes-plugin-conduit-quiet-mail --ref <commit> --enable
    hermes -p work gateway restart

Then the dashboard, as above. Once more for each further profile: its own
install, and its gateway.

- The first line also gives the tool to the main bot, from its gateway's next
  start. Hermes has one switch for the two. Every chat of a bot that has the
  tool carries its description along, about 3 KB.
- A dashboard started for a profile (`hermes -p work dashboard`) asks that
  profile's settings what is on. Then the first line needs no `--enable`.
- From a copy of this folder it works as well: put it in `plugins/` of the
  Hermes home, under its own name, and run `hermes plugins enable` with it.

In the app, Settings > Mail shows the lines for the bot that is open, and only
those for the place where the plugin is missing: with the bot, or with the
dashboard.

**To update it**, install the new commit over the old one, with `-p <name>` for
a profile's copy, and start the gateway and the dashboard again:

    hermes plugins install planecore/hermes-plugin-conduit-quiet-mail --ref <new commit> --force --enable

`hermes plugins update` says no to one that was installed at a commit, which is
what that is for. Drafts stay, those of version 0.1 too.

**To remove it**, run `hermes plugins remove hermes-plugin-conduit-quiet-mail`,
with `-p <name>` for a profile's copy, and start the gateway and the dashboard
again. The drafts stay until you delete `quiet-mail/` in that Hermes home.

## Files

A file that goes with an email is copied when the agent drafts it, so what the
person opened is what goes. A draft takes files only from:

- the folder the chat works in, as it was set for the chat or for this Hermes,
  and not wherever the agent's shell went;
- Documents, Downloads, Desktop, Pictures, Music, Movies and Videos in the home
  folder of Hermes' user, and in a bot's own `home`;
- Hermes' own folders for what was sent to a chat or made in one: its pictures,
  audio, videos, documents, screenshots and attachments, and a bot's
  `workspace`.

Not from the home folder itself, nor from another folder in it unless the chat
works in that one. A chat whose working folder is the home folder gets the
list above and no more.

Everywhere, these are refused:

- anything hidden, or in a hidden folder (`~/.ssh`, `~/.aws`, `~/.config`), and
  `~/Library` on a Mac;
- the rest of Hermes' home: its settings, its sign-ins, its chats, these drafts;
- names that are keys or stores of passwords (`id_*`, `*.pem`, `*.key`, `.env`,
  `credentials.json`, `kubeconfig`, `my passwords.txt`, `state.db`) and a copy of
  one such as `id_rsa.bak`;
- a file with a private key anywhere in its text, under any name;
- what Hermes' own file tools won't read or write;
- a folder, a pipe, a device, and a file with a second name on the disk (a hard
  link).

Links are followed first. What counts is where the file really is, and the
copy is read from the very file that was checked. The card shows its real name
and type, and opens it, before Send.

**If the chat's terminal is a sandbox or another computer**, a draft takes only
what was sent to the chat or made in it. Nothing comes from the sandbox, and
nothing from the host in its place.

**What that doesn't catch:** a secret under an everyday name, in an archive, or
written in another way (base64, a picture of it). And the agent can put a copy
of what it can read where a draft takes files from, with a shell or with
Hermes' own file tools. The person sees each file, its name and its size, and
can open it, before Send. Look at them.

## What is kept, and for how long

Drafts are in `quiet-mail/` in the profile's Hermes home, in plain text, as the
chat itself is. Only Hermes' user can open that folder, and the plugin puts its
rights back to that each time.

| | The files' copies | The text | Only how it ended |
| --- | --- | --- | --- |
| Sent, or declined | 1 day | 7 days | 90 days |
| Any other | 30 days | 30 days | 90 days |

All counted from the last change, and removed when the plugin is next used.
What a store may hold: 50 waiting drafts in one chat with its side tasks,
1,000 drafts whose text is kept, and 300 MB, with what was put aside. Above
that the tool says so and makes no new draft. To send or decline one makes
room among the 50 at once, among the 1,000 after a week, and among the 300 MB
after a day. One email takes 10 files, 14 MB of them, 200,000 characters, and
100 people in each of To, Cc and Bcc.

**To clear it at once**, delete `quiet-mail/` in that Hermes home
(`~/.hermes/quiet-mail`, or `~/.hermes/profiles/<name>/quiet-mail`). That is
every draft of that bot, with its files. A card then says that its draft isn't
there any more, and the next draft begins a new store. Do it while no email is
being sent.

If the store is damaged it is put aside in `quiet-mail/damaged-…`, a new one is
begun, and the tool says where the old one is. It goes after 30 days, or when
you delete it.

## What this can't stop

If the agent has another way to send email (Hermes' email gateway, an MCP
server, a command line mail client), turn that off.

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

(needs Python 3.11 or later, `fastapi` and `httpx`; not Hermes)

`tests/visible.json` is what has to come out of text with hidden characters in
it. The app's tests go by the same file.

MIT, as in `LICENSE`. It is a copy of `host/hermes-plugin-conduit-quiet-mail`
in Conduit Quiet's repository, where changes are made.
