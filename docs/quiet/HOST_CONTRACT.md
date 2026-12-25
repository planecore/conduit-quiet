# What Quiet asks of the host

Quiet needs **no change to Hermes and none to the notifier plugin**. Everything below runs on routes they already
have. The last section lists what would work better with a change, and what Quiet does without it.

## Feed and Ideas: two scheduled jobs

Each page is one ordinary Hermes scheduled job, created only when you tap Generate or Start thinking.

| Page | Job name | Schedule | Delivery |
| --- | --- | --- | --- |
| Feed | `Quiet Feed` | `0 7 * * *` | `local` |
| Ideas | `Quiet Ideas` | `0 8 * * *` | `local` |

- Created, edited and run through upstream's own scheduled-job calls. The job is found by its name.
- Runs are read from `GET /api/cron/jobs/<id>/runs?limit=7`, then each run's saved transcript.
- What you asked for, liked, turned down and accepted is kept in the job's prompt, so it follows you to another
  device and the next run reads it.
- Deleting the job, in the full UI or in Hermes, returns the page to its first state.
- Both are left out of Goals and of the activity sheet's Next.

The prompt asks for one fenced JSON block as the whole answer:

    Feed:  {"items": [{"emoji": "🎾", "title": "…", "body": "Markdown", "why": "…",
                       "card": {"title": "…", "rows": [{"label": "…", "text": "…"}]}}]}
    Ideas: {"items": [{"emoji": "🎁", "title": "…", "body": "…", "theme": "Home", "start": "…"}]}

`title` is required; the rest may be missing. `Conduit/Quiet/Feed/QuietDigest.swift` is the exact shape, and
`QuietDigestReader` skips anything it can't read rather than guessing.

Pulse cards and Inbox reports join the Feed, and open Pulse suggestions join Ideas, through the clients upstream has.

## Artifacts site

Read only. Quiet never calls a route that changes anything.

| Route | Use |
| --- | --- |
| `GET <site>/_api/list` | Library's Apps, with the `CF_Authorization` cookie |
| Each row's own `url`, on the same host only | A space, in a web view |

Signed out is a redirect to Cloudflare Access, which Quiet does not follow; it offers its own sign-in sheet. The
cookie is read from the site's own web storage in the app, with a copy in the Keychain. The address is typed in under
Connectors; none is built in.
The list was read signed in on 2026-12-25, on the Duo simulator. Quiet expects rows with `name`, `url`, `title`,
`description`, `public` and `updated`.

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

Hermes does not pause while someone is in control; Camofox has no lock to take. Hermes' `vnc_url` is not used: it is
an address on the host, which a phone can't open.

Read in noVNC 1.3 and 1.6, Camofox and Hermes' Camofox plugin on 2026-12-25. Checked against a stand-in page with
noVNC's names, not against a real Camofox.

## Would be better with a change

Nothing here is needed, and nothing in the app pretends it exists.

| Want | Without it |
| --- | --- |
| A like on an Inbox report | Reports have no ♡ |
| Goals from the agent's own list, nested, each with a status line | Scheduled jobs and workstreams; a workstream's checklist is its steps; the line is written from the last and next run |
| "Done" for a repeating job | Ticking one pauses it |
| More than 200 people in the phone's contacts (`MAX_CONTACTS` in the plugin's `phone_store.py`) | "Everyone" sends 200, the people picked first and then the fullest cards |
| A Live Activity for a long work, or for a long message from the computer only | Works have none; messages from the computer are off, since the relay starts one for each |
