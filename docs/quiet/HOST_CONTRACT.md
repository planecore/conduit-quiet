# What Quiet asks of the host

Quiet needs **no change to Hermes and none to the notifier plugin**. Everything below runs on routes they already
have, except what two small optional plugins of its own add: the browser's size and email drafts. The last section lists what would work better with a change, and what Quiet does without it.

## Feed and Ideas: two scheduled jobs

Each page is one ordinary Hermes scheduled job, created only when you tap Generate or Start thinking.

| Page | Job name | Schedule | Delivery |
| --- | --- | --- | --- |
| Feed | `Quiet Feed` | `0 7 * * *` | `local` |
| Ideas | `Quiet Ideas` | `0 8 * * *` | `local` |

- Created, edited and run through the dashboard's own routes (`/api/cron/jobs`, `/pause`, `/trigger`), as upstream
  does. The job is found by its name.
- **Each is one job for all the agents**, in Hermes' first profile: on a host with several, Hermes lets only that one
  search the others' chats. The prompt lists the agents, asks for a look at each one's recent chats with
  `session_search` and its `profile`, and an idea can name the agent to do it.
- Jobs from when each agent had its own are gathered into that one, with what they asked for, liked, turned down and
  wrote. Then they are paused, not deleted. A list you paused yourself stays paused.
- `/trigger` can hold its answer until the run is over, so Quiet looks for the run meanwhile and takes a timeout as
  started. Only a refusal is shown.
- Their finished runs don't notify: Quiet turns that off once for each job, where the plugin offers the choice.
- Runs are read from `GET /api/cron/jobs/<id>/runs?limit=7`, then each run's saved transcript.
- What you asked for, liked, turned down and accepted is kept in the job's prompt, so it follows you to another
  device and the next run reads it.
- Deleting the job, in the full UI or in Hermes, returns the page to its first state.
- Both are left out of Goals and of the activity sheet.

The prompt asks for one fenced JSON block as the whole answer:

    Feed:  {"items": [{"emoji": "🎾", "title": "…", "body": "Markdown", "why": "…", "link": "https://…",
                       "image": "https://…", "card": {"type": "timeline", "timeline": […]}}]}
    Ideas: {"items": [{"emoji": "🎁", "title": "…", "body": "…", "theme": "Home", "start": "…",
                       "agent": "profile"}]}

`title` is required; the rest may be missing. `Conduit/Quiet/Feed/QuietDigest.swift` is the exact shape, and
`QuietDigestReader` skips anything it can't read rather than guessing.

**Cards.** A feed item's `card` is one of the chat's (`conduit_show`), in the same shape: a timeline, list, stats, chart,
weather, comparison, places, table, progress or callout. The prompt shows the agent the shapes, so this needs no plugin
and no tool. The Feed's are to look at: their buttons and `live` name are dropped, other kinds aren't shown, and neither is
a photo that isn't on the open web. A card that can't be read is left out and its item stays. The older
`{"title", "rows"}` is still read.

**A prompt from before** is brought up to date the next time Quiet opens the page, in its place: only the app's own words,
the request and the lists are written anew. What somebody added around them, before, after or between, stays where it is,
and a request whose marks were taken off is still found. Quiet knows its own earlier words by their hash (`former` in
`QuietDigestPrompt`). Where they were changed, it can't tell whose words are whose. Then it leaves them, and writes only the request,
the lists and the agents. The page's prompt sheet says so and offers the app's own; taking that replaces the rest.

**Pictures.** `link` is the page an item is from. The iPhone reads that page's head, or the first page's the item's words
link, and takes the picture it names for links to it (`og:image`). An agent reads a page as text and rarely sees such an
address, so it is asked for the page and not for the picture. An `image` it does give comes first. Both are loaded by the iPhone
itself, only over https and only from the open web, never from an address on your own network or tailnet, and without
cookies. An item with no picture shows none.

Pulse cards and Inbox reports join the Feed, and open Pulse suggestions join Ideas, through the clients upstream has.

## Artifacts site

Read only. Quiet never calls a route that changes anything.

| Route | Use |
| --- | --- |
| `GET <site>/_api/list` | Library's Apps, with the `CF_Authorization` cookie |
| Each row's own `url`, at the address you typed | A space, in a web view |

The site names its public address in every `url`, so one reached another way, such as `tailscale serve`, has each page
opened at the address you typed instead. There the tailnet is the sign-in. Checked over a tailnet on 2026-12-25.

Signed out is a redirect to Cloudflare Access, which Quiet does not follow; it offers its own sign-in sheet. The
cookie is read from the site's own web storage in the app, with a copy in the Keychain. The address is typed in under
Connectors; none is built in.
The list was read signed in on 2026-12-25, on the Duo simulator. Quiet expects rows with `name`, `url`, `title`,
`description`, `public` and `updated`.

Its list names each app by the site's own public address, whatever address the list was read through. Quiet takes the
site's other names from there, to open a link the agent sent at the address in Settings.

## The agent's browser

The card in Chat reads the turn's own `browser_*` steps: `url`, `title`, `success`, `error`, and the
`screenshot_path` that `browser_vision` returns, read the way upstream reads a chat's files. Nothing to set up.

Live view and control need Camofox's own viewer (noVNC), which is off by default. Quiet opens
`<address>/vnc.html` with noVNC's settings (`autoconnect`, `resize=scale`, `view_only`), and takes over by turning
noVNC's "View only" off. The address is in Settings, https only, and shares the Artifacts site's web storage, so one
Cloudflare Access sign-in can serve both.

Once, on the server:

1. Start Camofox's container with `ENABLE_VNC=1`, `VNC_BIND=0.0.0.0`, `VNC_PASSWORD` set, and
   `-p 127.0.0.1:6080:6080`.
2. Put an https address in front of port 6080 that only its owner can open: a Cloudflare tunnel behind Access, or
   `tailscale serve`. Never publish the port itself: whoever opens it drives the browser.
3. Enter the address in Settings, Agent's browser.

A viewer with a password asks for it once, in the app. The password is typed into noVNC's own form, kept in
iCloud Keychain once it was right, and given by itself from then on, so the live view in the chat works too. VNC
itself reads only the first 8 characters. Settings, Agent's browser, forgets it.

**Only the browser's window shows.** The stream is always the server's whole screen, `VNC_RESOLUTION`, black around the
window. Quiet reads the screen's size and the window's edges from the picture itself twice a second, and places the web
view so that only the window is in sight. noVNC still maps the touches. Nothing assumes 1920×1080. A window that
reaches further shows at once; a smaller one after 3 seconds, and never while you're in control unless Quiet asked for
it.

**The page takes the screen's shape** with the small plugin in `host/hermes-plugin-conduit-quiet-browser`. Camofox can resize a page
(`POST /tabs/<id>/viewport`, from 1.19), but its control API has no sign-in and must stay on the server, so the app
never calls it. The plugin adds two routes behind Hermes' own sign-in, both for the tabs of the chat they name:

| Route | |
| --- | --- |
| `POST /api/plugins/hermes-plugin-conduit-quiet-browser/viewport` | `session_ids`, `width`, `height`. Quiet asks when the page opens and once a turn or a fold has settled, then sees from the picture how much of the window is toolbar, and asks again if needed, three times at most. When two devices show the same browser, one gives in after two rounds. The size stays after the page is closed |
| `POST /api/plugins/hermes-plugin-conduit-quiet-browser/typing` | Whether a text field is selected: yes, no, or unknown (a field in another site's frame). Asked after a tap or Return while in control, to open or close the keyboard. It never says what is in the field |

`VNC_RESOLUTION` can stay as it is: a window is never asked to be larger than the server's screen. Without the plugin
the whole window shows, and the keyboard opens with its button. Hermes installs plugins from a git repository only, so
the folder has a public copy, `planecore/hermes-plugin-conduit-quiet-browser`, and "Fit to screen" installs that one. A change to the folder
has to be pushed there too. The plugin was called `quiet_browser` until 0.2.0, and the app still asks that name's
routes where the new ones are missing. An older Hermes takes a new plugin's routes in at its next start only, and the app says so.

noVNC's own toolbar is hidden. Keys go to its hidden text field, one at a time.

**Several agents at once** share the server's one screen: Camofox opens every window there, and the app shows whichever
is on top. Take over acts on that window, which can be another agent's. Closing and hiding follow the turn of the chat
on screen only. Camofox 1.19 can bring one user's window to the front (`POST /sessions/<user>/front`); the plugin doesn't
use it yet. Read in Camofox's source, not tried with two agents.

Hermes does not pause while someone is in control; Camofox has no lock to take. Hermes' `vnc_url` is not used: it is
an address on the host, which a phone can't open.

Read in noVNC 1.3 and 1.6, Camofox and Hermes' Camofox plugin on 2026-12-25. The password was checked with noVNC 1.6's
real page over a stand-in VNC server, and that a real one asks for a password; never signed in to a real Camofox. The
plugin has its own tests against a stand-in Camofox, and has not run in a real Hermes.

## Cards

Nothing is asked of the host. The cards are upstream's (`conduit_show`, and `/boards/taps` for a button that Hermes acts
on), and the tool's own description tells the agent when to use one. What was answered is read from the chat: a button
or a choice sends a message, and that message below the card is its answer. So nothing is kept for it, on the host or
on the device.

What was typed or picked in a card's fields before a button is tapped is kept by upstream in memory only. It is gone
after a relaunch, and isn't on other devices.

## Email drafts

The agent writes an email, the person reads it in the chat, and the app sends it. This needs the small plugin in
`host/hermes-plugin-conduit-quiet-mail`. Without it the app works as before, and Settings > Mail says how to get it.

**The host can't send with it.** The plugin has no password, no mail server and no route that sends. The app signs in to
iCloud's server itself, with a password that is in that device's Keychain alone: not synced, not in `conduit-prefs`, not
in a log, and not asked of the host.

The agent gets one tool, `quiet_mail_draft`, which makes a draft, changes one or says how one stands. Its answer names the
draft; the app then reads it from the plugin, behind Hermes' own sign-in. Every route takes `?session=…`, once for each id
the open chat has:

| Route, under `/api/plugins/hermes-plugin-conduit-quiet-mail/` | |
| --- | --- |
| `GET drafts/<id>`, `GET drafts` | A draft, or a chat's |
| `GET drafts/<id>/attachments/<n>?revision=…` | A file's bytes. The app checks their size and SHA-256 against what the card lists. The copy is made when the agent drafts, of the file a link ends at and under that file's name |
| `POST drafts/<id>/edit` | The person's own version, as a new revision |
| `POST drafts/<id>/claim` | One device's turn to send one revision. 409 for any other device, and for an older revision |
| `POST drafts/<id>/renew` | Keeps the turn while the device works. With `last` it asks to send the last line. 409 once the turn is over |
| `POST drafts/<id>/outcome` | `sent`, `uncertain`, `declined`, or `draft` when nothing was sent. `sent` is taken from a device that asked for the last line, and for an `uncertain` one from any: the person found it. 409 for a draft nobody was sending |

401 without a sign-in, 403 for another chat's draft, 410 for one that isn't kept, 422 for what doesn't fit, 503 for a store that is
busy or can't be read. Nothing else comes from the plugin.

- **A draft is its chat's.** The tool and the routes give it to the chat it was begun in, in that bot. The same chat under a
  new session id (compacted, opened again, on another device) is that chat, and so is a side task's with the chat that started
  it, in both directions; the card says so. Another chat's agent is told that the draft is another's and whether it waits or
  was sent, and nothing else. Its app gets a 403. Hermes' session store decides, and where it can't be read the plugin answers
  503. A draft without a noted chat opens in the app, whose card says that, but not for an agent. Limits: Hermes' own search
  over sessions, and a shell, still read whatever Hermes' user can.
- **One device sends, however slow it is.** It renews its turn every 30 seconds. After ten minutes without a word the turn is
  over: the draft waits again, or, if that device had asked for the last line, may have been sent. Before the last line,
  without which the server has nothing, the device needs the host's yes, less than a minute old by a clock that runs while it
  sleeps. So one that was asleep or cut off stops there when another has the turn. Until then the other says "It's being sent
  from another of your devices."
- **The plugin is needed in two places.** The bot's gateway loads plugins from its own profile, the dashboard its routes from
  Hermes' main folder, and each only if it is on in that profile's settings. Settings > Mail asks both and says which lacks
  it. The plugin's README has the lines.
- **What goes is what was on the screen.** The app sends its own copy of the card, never what the host has by then. A
  draft the agent changed has a new revision: the card says so, and has no Send until the new one was shown.
- **Nothing that doesn't show goes along.** The plugin and the app take the same characters out of the subject, the text, names, file
  names and what is shown of the email it answers: `drafts.py` `visible` and `QuietMailText`, held together by
  `tests/visible.json`. The plugin's `hidden` is how many it took, the app adds what it finds itself, and the card says so. Of
  the email it answers only the Message-ID is sent along, and the card shows it. Limits: letters that look like others, and how
  something is worded.
- **A draft takes files from few places**: the chat's working folder; Documents, Downloads, Desktop, Pictures, Music, Movies and
  Videos in the home folder, and not the home folder itself, whether or not the chat works there; and Hermes' own folders for
  what was sent to a chat or made in one. Nothing hidden, nothing else of Hermes' home, no names that are keys or stores of
  passwords, nothing with a private key in its text, nothing that Hermes' own tools won't read or write, and no file with a
  second name on the disk. The file is opened first, and what was checked is what is copied. With a terminal in a sandbox or on
  another computer only what was sent or made in the chat goes: nothing from in there, and nothing from the host in its place.
  Limits: a secret under an everyday name or in an archive isn't known for one, and the agent can put a copy where a draft may
  take it. The card shows each file before Send.
- **The host's word sends nothing.** Every state it reports, true or not, only changes what the card says. Send is a tap.
- **The agent hears the outcome** as the person's own message in the chat Send was tapped in, and can ask the tool.
  Neither can become a send. If that chat isn't open when it ends, the words wait on that device, over a relaunch too,
  until it is.
- Drafts are on the host in plain text, readable by Hermes' user, as the chat itself is. A sent or declined one's files go after a
  day and its text after a week, any other's after 30 days. How it ended is known for 90. There is room for 50 waiting drafts in a
  chat with its side tasks, 1,000 in all and 300 MB. A store found damaged is set aside, and a new one begun. One of version 0.1
  is brought over. The plugin's README says how to clear it by hand.

**Its public copy** is `planecore/hermes-plugin-conduit-quiet-mail`, which is this folder and nothing else. Change it here, with a
new version in `plugin.yaml` and `dashboard/manifest.json`, then fill an empty clone of that repository from a commit of this one:

    git archive <commit>:host/hermes-plugin-conduit-quiet-mail | tar -x -C <the clone>

Before it is pushed, `hermes plugins validate <the clone>` has to say "security scan — safe". Hermes' installer makes the same check and
asks about, or refuses, what doesn't pass.

**The app installs one commit of it**, the one it was made with (`ref` in `plugins.manage`, `--ref` in the lines Settings shows), since a
plugin has all of Hermes' rights and whoever could push there would have them too. After each push put the whole commit
(`git rev-parse HEAD` in the clone) in `mailCommit` in `Conduit/Quiet/Settings/QuietHostPlugin.swift`. Until it is a commit the app
installs nothing and shows the way by hand, and `testTheMailPluginIsInstalledAtTheCommitThisBuildGoesWith` fails. Hermes moves
such an install only with `install --force --ref <new>`: `plugins update` refuses it. The app doesn't say yet when the one on the
host is older than its own.

### If the agent can read the mailbox

Reading mail is Hermes' own: its Himalaya skill, for example. The app has no mailbox and doesn't look for one. The draft tool
takes what the agent read of the email it answers (Message-ID, who, when, the quote), so a reply joins its
conversation. The app checks the id, and uses the rest only to show what is answered and to warn when a reply goes to
someone who wasn't on it.

**An iCloud app-specific password isn't limited to reading.** Apple has no read-only one: the same password signs in to
IMAP and to SMTP. If Himalaya's configuration holds one, or a command that prints one, anything with a shell as that user can
send with it, whatever "read only" means in Himalaya. Keeping the app's own password off the host doesn't change that, and
neither does the plugin's hook, which turns back `himalaya message send` and the like. It is a rail against a mistake.

What closes it, and what each costs. Written from documentation; none was set up or tried here.

| Way | Closes | Costs |
| --- | --- | --- |
| **A mirror of the mailbox made by another user** (isync's `mbsync`, `Sync Pull`, to a Maildir the agent can only read, which Himalaya reads). **Recommended** | The agent's user has no password at all, so nothing to send with or to take | Disk for the mail, some minutes' delay, one service. `mbsync` makes folders 0700 and emails 0600, so the service has to open them to a shared group after each sync; running `mbsync` as the agent's user instead gives the password back. The agent reads with `himalaya message read --preview`, as a read without it renames a file and likely fails there. `message export` and `attachment download` have no such option: they need a second copy the agent may write to |
| A read-only IMAP proxy run by another user (Dovecot, `imapc` with its ACL plugin) | The same, with live mail | More to set up, and a mistake in its rules gives it back |
| No way out on ports 25, 465 and 587 for the agent's user or container | Sending from this host | A few lines; worth nothing against root, or a password used from elsewhere. Add it to one of the above |
| The hook | The agent's own mistakes | Nothing |

Make the app **its own** app-specific password, not the one Himalaya uses. Either can then be revoked alone. The plugin's
README has the details.

Mail is also other people's words. A letter can tell the agent to write to a stranger, or to attach a file. That ends as a
draft on the screen, which is why the card names an address never written to, a name that shows another address, a letter
in an address that only looks Latin, and a reply to someone who wasn't on the email.

## MCP servers

One list for all the agents, over the calls upstream's Connectors tab makes for one profile at a time:
`GET /api/mcp/servers`, `/api/mcp/catalog`, `PUT /api/mcp/servers/<name>/enabled`, `POST .../test`, `DELETE`,
`/api/mcp/catalog/install`, and `mcp.servers.add`, `set_api_key` and `oauth.*` on the gateway.

Hermes keeps servers, keys and sign-ins for each profile apart. "All agents" is therefore the same change made for each,
and one that fails is named while the others go on. An agent that doesn't have a server gets a copy of the entry as
another agent's config has it. Keys the entry only names (`${GITHUB_TOKEN}`) are asked for, and each agent signs in to
OAuth servers for itself.

## Would be better with a change

Nothing here is needed, and nothing in the app pretends it exists.

| Want | Without it |
| --- | --- |
| A like on an Inbox report | Reports have no ♡ |
| Goals from the agent's own list, nested, each with a status line | Scheduled jobs and workstreams; a workstream's checklist is its steps; the line is written from the last and next run |
| "Done" for a repeating job | Ticking one pauses it |
| More than 200 people in the phone's contacts (`MAX_CONTACTS` in the plugin's `phone_store.py`) | "Everyone" sends 200: the people picked, then anyone your last messages named, then the fullest cards. Someone named in a message is swapped in before it is sent. The agent can't look up the rest by itself |
| A Live Activity for a long work, or for a long message from the computer only | Works have none; messages from the computer are off, since the relay starts one for each |
