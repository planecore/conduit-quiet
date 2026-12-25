# Performance: Quiet against the full interface

Measured on 2026-12-25 on the iPhone Duo simulator (iOS 27.3, opened, on an Apple silicon Mac) with optimized
builds. **Not measured on a phone, and not with a real Hermes:** no figure here covers the network, a long real chat
or a reply streaming in. Compare the columns with each other, not with a phone.

## Signed out: upstream's own app and Quiet

Release builds, four launches each in two rounds; medians, or the two rounds' medians where they differ.

| | Upstream | Quiet |
| --- | --- | --- |
| Launch to first frame | 1.73 and 1.98 s | 1.74 and 1.83 s |
| Memory | 42 MB | 41 MB |
| CPU at rest | 3.8 to 4.0% of a core | 0.2% |
| App size (simulator, one architecture) | 356 MB | 367 MB |

At rest upstream redraws the drifting backdrop behind its sign-in screen. Quiet's background is flat.

## Signed in to the sample chats: one build, both interfaces

Four launches each, taking turns. The full interface opens on Bots and Quiet on the main chat, so the memory isn't for
the same screen.

| | Full interface | Quiet |
| --- | --- | --- |
| Launch to first frame | 2.41 s | 2.35 s |
| Memory | 58 MB | 62 MB, with the chat drawn |
| CPU used in the first 6 s | 7.2 s | 7.0 s |
| CPU at rest | 1.9% of a core | 0.5% |

| Quiet, elsewhere (two launches each) | Memory | CPU at rest |
| --- | --- | --- |
| Library with the sample's apps | 67 MB | 0.5% |
| Chat with a browser card | 63 MB | 0.6% |
| The agent working, before | 63 MB | 12% |
| The agent working, now | 64 MB (Debug build) | 0.6% (Debug build) |

The last pair is the one thing this pass changed: the three dots were the system's symbol effect, which draws every
frame inside the app. Core Animation moves them now.

**So launch is the same, not faster.** What Quiet saves is work at rest.

## The Release build: file by file against whole targets

Upstream compiles each target of a Release build whole, on one core; the app's is 1,014 files. `project.quiet.yml` sets
`SWIFT_COMPILATION_MODE: singlefile`, which uses them all. Same source, M3 Pro, 2026-12-25:

| | Whole | File by file |
| --- | --- | --- |
| Clean build | 13:42 and 14:42 | 5:39 |
| Build after a few changed files | 12:49 | 5:49 |

And what they build, on the sample chats, two rounds of four launches each, taking turns:

| | Whole | File by file |
| --- | --- | --- |
| Launch to first frame | 2.52 and 2.38 s | 2.58 and 2.39 s |
| Memory | 63 MB | 63 MB |
| CPU used in the first 6 s | 7.5 and 7.0 s | 7.4 and 7.2 s |
| CPU at rest | 0.6% of a core | 0.6% |
| App size (simulator, one architecture) | 359 MB | 352 MB |

No difference beyond the launches' own spread. Not measured: long real chats, and a phone.

## Opening the sidebar

Twenty moves, Debug builds, two rounds taking turns (`-QUIET_UI_TEST_DRAWER 1`):

| | Before | Now |
| --- | --- | --- |
| Time frames were late, for each move | 66 and 64 ms | 9 and 8 ms |
| The longest frame of a move, median | 67 and 71 ms | 25 and 17 ms |

Opening it used to redraw the whole window. Now only the card and the sidebar follow it.

## Hidden features do no work in the background

Read in the code, since the sample has no server to count requests against. Each of these starts only from a screen
Quiet doesn't show, so nothing had to be switched off and no upstream file was edited for it:

| Feature | What starts it |
| --- | --- |
| Group rooms, invites and room approvals | `refreshGroupChatSupport`, from the Bots list and upstream's shell |
| Live status of every bot | `runBotsHomeLiveStatus`, from Bots and a bot's page |
| Tasks boards | Their own screens |
| Studio, computer control and work docks | Their own views |
| A room's 3 second poll | An open room; a notification can still open one |
| Guest chats | A chat someone else shared and you joined on this phone; none joined, none runs |

Kept on purpose: what waits for you (approvals), the Inbox reader (Feed), phone bridges, voice, the Watch, and other
dashboards if you combined some. Quiet itself polls only a Feed or Ideas run in progress. Pictures of Library's apps
are taken only while Library shows.

`::preview` pages in a chat load as their rows come on screen: the transcript is upstream's `UICollectionView`.

## Measure again

On a phone, use Instruments' App Launch and Animation Hitches templates on a Release build, once in each interface
(Settings > Advanced > Use full Conduit UI). Upstream's connection report, in its support sheet, gives launch to a ready
chat against your own Hermes.
