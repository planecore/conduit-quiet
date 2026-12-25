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
cookie is read from the site's own web storage in the app, with a copy in the Keychain. The address is in Settings. The list was read signed in on 2026-12-25, on the Duo simulator. Quiet expects rows with `name`, `url`, `title`, `description`, `public` and `updated`.

## Would be better with a change

Nothing here is needed, and nothing in the app pretends it exists.

| Want | Without it |
| --- | --- |
| A like on an Inbox report | Reports have no ♡ |
| Goals from the agent's own list, nested, each with a status line | Scheduled jobs and workstreams; a workstream's checklist is its steps; the line is written from the last and next run |
| "Done" for a repeating job | Ticking one pauses it |
