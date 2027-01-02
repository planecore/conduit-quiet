# Conduit Quiet: plan

Phase 0 result, including `ADDENDUM-1.md`. Based on upstream `462c1612`, on branch `quiet/main`. No upstream file has been changed.

## 1. Approach

Quiet replaces the layer inside upstream's `MainView`, not the app's entry point.

`ConduitApp` → `RootView` (sign-in, Face ID, link sheets) → `MainView` (voice sheets, banners, model picker) → **`QuietRootView`** or `V2Shell`

Switching there keeps sign-in, the privacy lock, all live-voice sheets, "Hermes needs you" polling and upstream Settings working without copying them. The phone bridges start in `ConduitAppDelegate`, so the switch doesn't touch them.

### Chat: host upstream's `ChatView`, replace what it draws

`ChatView.swift` is 6,783 lines. Much of it is behavior we need: scroll restoration, saved copies while connecting, reconciling with other devices, revealing a waiting question. Rebuilding that would be the largest risk in the project.

So Quiet keeps `ChatView` and hooks three points:

| Hook | Quiet result |
|---|---|
| `ChatView.transcriptRow` | `QuietMessageRow`: plain bubbles, no toolbars, system long-press menu |
| `ChatView.bottomBar` | Composer only; none of upstream's docks |
| `ComposerBar.composerContent` | `+`, field, mic, send/stop. Drafts, attachments, paste and dictation stay upstream's |

"Worked for 12s" already exists upstream as an option (`foldsProgressNotes`). It is saved on the host and would change your other devices, so Quiet applies it on this phone only.

### Shell

- A custom `HStack`, not `NavigationSplitView`: the split view can't host the rail inside the Duo's status strip.
- Strip geometry comes from upstream's `V2StatusStrip`, and the fold from `WindowFold`. Nothing is hard-coded.
- One `ChatView` instance stays mounted across folds, so scroll position and state survive.

### Look: `QuietTheme`

- The ten tokens from the addendum become asset catalog colors with light and dark values, under `Conduit/Quiet/`. Quiet views use nothing else.
- One flat `background` everywhere. Upstream draws its glow, gradient and wallpaper through one view, `ConduitBackdrop`, used in 39 places including sign-in and live calls. One branch there makes all of them flat in Quiet.
- Glass only on the rail buttons, tab capsule, composer, drawer bottom bar and name pill. The feed prompt is a solid `surfaceAgentBubble` capsule, because the addendum overrides the glass one in the brief.
- Upstream views reused inside Quiet (approval cards, links, code) read their accent from the SwiftUI environment. Quiet sets it to `accent` at its root, so they follow without touching the saved `app.accent`.
- Settings > Advanced gets the flat background too, but keeps upstream's rows and controls.
- Each phase samples simulator screenshots against the tokens, starting with an exact `#FCFCFC` background.

No Quiet views exist yet, so there is nothing to migrate.

### Synced preferences

Quiet reads and writes the same keys through the same plugin route, using upstream's `AppState+SyncedPreferences` unchanged.

- **Sync is off by default upstream**, so a fresh install would not pick up your preferences. On the first Quiet sign-in, if the host already has a set, Quiet turns sync on and takes the host's copy. It never uploads over it.
- Voice, dictation and read-aloud values are used by the code Quiet keeps, so they apply as they are.
- `app.tabs`, `app.main_button_new_chat`, `app.chat_font_style` and `app.accent` still sync to the phone, but Quiet neither shows nor writes them. A unit test will check this.

## 2. Feature inventory

"Advanced" means reachable through Settings > Advanced, either in upstream Settings or by switching to the full Conduit UI.

| Upstream feature | In Quiet |
|---|---|
| Bot Chat of the active profile | **Keep**: Chat |
| Chat streaming, steering, stop, reactions, reply | **Keep**: Chat |
| Approvals, questions, password and connection requests | **Keep**: inline in Chat, and in the activity sheet |
| Session list, pin, delete | **Keep**: Side chats |
| Session search | **Keep**: Search |
| Gateway chats (WhatsApp, Telegram…) | **Keep**: Channels |
| Live voice, all providers | **Keep**: phone button; provider in Settings > Voice |
| Voice messages | **Keep**: hold the composer mic. Dictation goes |
| Pulse | **Keep**: Feed; suggestions in Ideas |
| Inbox feeds | **Keep**: Feed |
| Scheduled jobs | **Keep**: Goals; full editor is Advanced |
| Bot workstreams | **Keep**: Goals and the activity sheet |
| Live Pages | **Keep**: Library > Pages, Spaces |
| Conduit Artifacts, saved files | **Keep**: Library > Files |
| Markdown, code, math, tables, cards, `::preview` | **Keep**: Chat, with less chrome |
| Calendar, Health, location, Focus, contacts, photos, Shortcuts, share sheet | **Keep**: Settings > Connections |
| Notifications, Live Activity, widgets | **Keep** as upstream |
| Watch, CarPlay | **Keep** as upstream |
| Sign-in, saved dashboards, Face ID | **Keep** sign-in as upstream; management is Advanced |
| Bot name and picture | **Keep**: Settings |
| Model picker, providers, helper models, memory | Advanced |
| Skills, tools, plugins, hosted apps | Advanced |
| Pulse schedule and sources | Advanced |
| Appearance, app icon, glow, text style | Advanced; affects only the full Conduit UI |
| Sync across devices | **Keep**: on from first sign-in |
| Wake phrase, speech servers | Advanced |
| Combined dashboards, profiles | Advanced |
| Diagnostics, connection timeline | Advanced |
| Bots Home, bot directory and categories | Hidden |
| Group rooms, linked rooms, guests | Hidden |
| Kanban, Studio, Code, Places | Hidden |
| Projects, categories, archive, starred, filters | Hidden |
| The agent's browser | **Keep**: a card in Chat, and full screen to watch and take over (HOST_CONTRACT.md) |
| Folder browser, workspace files, shared browser, Bot Screen | Hidden |
| Context ring, cost, tokens per second, plan limits | Hidden |
| Suggested replies | **Keep**: Chat, inside the last bubble |
| Slash command suggestions, other predictions | Hidden |
| Queue, plan, background-work and computer-control docks | Hidden |
| Diff and review sheets | Hidden; the inline card stays |

Two hidden items affect safety. The computer-control dock holds a **Stop** button, and a restart can leave a queued message that only the queue dock shows. Quiet puts both in the activity sheet when they apply.

## 3. Data sources

All paths are under `Conduit/`.

| Quiet surface | Source | Status |
|---|---|---|
| Main chat | `AppState+OpenChat`: `openBotChat`, `openBotChatFromHome` | Confirmed |
| Avatar and name | `AppState+BotMode`: `shownBotRoster`, `botAvatarImage(for:)` | Confirmed |
| Send, steer, stop | `sendMessage`, `steer`, `cancelCurrent` | Confirmed |
| Status line | `isBusy`, `BotWorkStore`, `NeedsYouStore`, `CronJob.nextRunAt` | Confirmed; text generated on the phone |
| Approvals and questions | `NeedsYouStore`, `openNeedsYou`, `respondToApproval`, `respondToClarify` | Confirmed |
| Side chats | `loadSessions`, `openListedSession`, `startNewChat`, `deleteSession`, `runChatListPolling` | Confirmed |
| Channels | `SessionSource.gatewayPlatforms`, `sessionCategory(for:)`, `ChatReadState` | Confirmed |
| Voice | `openVoiceConversation(PendingVoiceIntent)` | Confirmed |
| Feed: Pulse | `refreshPulseFeed`, `PulseClient.feed/rate/markSeen/dismiss` | Confirmed |
| Feed: reports | `refreshFeeds`, `FeedsClient.reports/mark` | Confirmed; no like (gap 2) |
| Feed: Discuss | `askHermes(about:)` for reports, a seeded new chat for Pulse | Confirmed |
| Feed: ⓘ | `PulseCard.why`, `looked`; feed name for reports | Confirmed |
| Feed prompt | `PulseState.note`, `PulseClient.update(["note":])`, `sendReport()` | **Exists**, up to 1,500 characters. Drives Pulse only (gap 3) |
| Ideas | `PulseProposal`, `doPulseCard`, `rate(card:up:reason:)` | **Partial**: calendar and reminder suggestions only (gap 1) |
| Goals: jobs | `loadCronJobs`, `loadCronRuns(for:)`, `performCronAction`, `deleteCronJob` | Confirmed |
| Goals: workstreams | `refreshBotWork(profile:)`, `actOnWorkstream` | Confirmed |
| Library > Apps | Artifacts site `GET /_api/list` | Signed out, it returns 302 to Cloudflare Access as described. Signed in: not tested |
| Library > Pages | `PagesClient.list/meta/html` | Confirmed |
| Library > Files | `ArtifactsClient.page`, `ArtifactPins` | Confirmed |
| Spaces | Ordered `{kind, id}` list on the phone | New, local |
| Search | `SessionContentSearchModel` | Confirmed |
| Connections | Existing settings pages for each bridge | Confirmed |
| Synced preferences | `syncedPreferenceSlots`, `hostHasSyncedPreferences()`, `setSyncedPreferencesEnabled(_:start:)` | Confirmed |

"Confirmed" means found and read in the code. None of it has been run against a live Hermes host yet.

**Artifacts sign-in:** use the `WKWebView` sheet. `ASWebAuthenticationSession` keeps its cookies where the app can't read them, so it can't hand over `CF_Authorization`.

## 4. Upstream files to touch

| File | Change | Why |
|---|---|---|
| `Views/RootView.swift` | One branch in `sidebarLayoutContent` | The Quiet switch |
| `Views/ChatView.swift` | Two branches | Rows and bottom bar |
| `Views/Components/ComposerBar.swift` | One branch and its Quiet layout | Its state is private to the file |
| `Services/AppState+FarChatSettings.swift` | One line in `chatDisplayPreferences` | Local "Worked for" folding |
| `Shared/NotificationE2E.swift`, `Shared/Notifications/NotificationAvatarFiles.swift`, `Shared/Widgets/WidgetSnapshotStore.swift`, `Shared/Widgets/PulseWidgetFeed.swift` | One constant each | App Group ids are hard-coded |
| `Theme.swift` | One branch in `ConduitBackdrop` | No gradient on any screen |
| `ConduitWatch/Info.plist` | Two values | Watch pairing ids are hard-coded |

That is ten files. Every edit gets a `// QUIET:` mark (an XML comment in the plist) and a row in `UPSTREAM_TOUCHES.md`.

### Identity: no change to `project.yml`

`project.yml` sets each bundle id on its target, and target settings override an xcconfig. Referencing `Quiet.xcconfig` from there would have no effect unless all seven ids were edited too.

Instead, a new `project.quiet.yml` includes upstream's spec and overrides it, taking values from `Config/Quiet.xcconfig`. I checked that XcodeGen 2.49.1 merges an override like this for the team and the app's bundle id. The command becomes:

`xcodegen generate --spec project.quiet.yml`

Quiet also gets its own entitlement files under `Config/`, so upstream's stay untouched. App Group ids are derived from the bundle id (`group.<bundle id>.notifications` and `.launcher`), which gives upstream's current values for upstream's id.


## 5. Host gaps

These go into `HOST_CONTRACT.md` with routes and JSON shapes. Until the host has them, Quiet shows less rather than inventing data.

| # | Gap | Until then |
|---|---|---|
| 1 | Ideas as a list with themes, and accept / more like this / not interested | Shows Pulse suggestions; otherwise "Not available yet" |
| 2 | Like on an Inbox report | No ♡ on reports |
| 3 | A feed prompt that also drives Inbox feeds | The card edits the Pulse note |
| 4 | Goals from a list the agent keeps, with nesting and "done" | Only jobs and workstreams, flat |
| 5 | A one-line goal status written by the agent | Generated from next run, last result or state |
| 6 | An `emoji` field on feed items, ideas and goals | First emoji in the title, else an SF Symbol |

## 6. Performance

### Background work

Most hidden features poll only while their screen is mounted, so Quiet avoids that work by not showing them.

| Work | Interval | In Quiet |
|---|---|---|
| Bots Home live status | 10 s | Never mounted |
| Kanban board and task | 8 s, 4 s | Never mounted |
| Room invites and room reads | 3–30 s | Never mounted |
| Computer control, live work and task docks | 4–15 s | Not mounted; the activity sheet reads while open |
| Reply speed reader | per reply | Not mounted |
| Chat list | 4–120 s | Only while the sidebar or drawer shows |
| Open chat sync | 5 s check | Keep |
| Needs you | 20 s | Keep: approvals depend on it |
| Inbox reader | 60–300 s | Keep: Feed depends on it |
| Other combined dashboards | on connect | Runs only if you combined dashboards; left alone |

`::preview` web views and rows are already lazy, because the transcript is a `UICollectionView`. I'll measure streaming before changing anything there.

### Baseline

Upstream, unmodified, on the iPhone Duo simulator (iOS 27.3), signed out:

| Measure | Result |
|---|---|
| Launch to first frame, Release | 1.78 s median (12 launches in two batches, 1.76–2.50 s) |
| Same, Apple's Settings app | 1.92 s median (3 launches) |
| Memory on the sign-in screen, Release | 43 MB |
| CPU while idle on the sign-in screen | 0.54 s over 15 s, about 4% of a core |
| App size, Release simulator build | 355 MB, of which the main binary is 263 MB |

First frame is Apple's own launch signpost, from launch request to first frame. Settings takes as long as Conduit, so 1.8 s is about the simulator's floor, not Conduit's cost.

**Not measured:** anything after sign-in, which is where the app would feel heavy: time to a ready chat, memory with a long chat, background CPU and streaming. That needs a host. Upstream already records launch to chat ready in its connection timeline, so the same numbers can be compared before and after.

### Build

- Debug and Release both build for the simulator with `xcodegen generate` and `xcodebuild`, with signing off.
- Both leave out `LiquidOrb.metal`, because this Mac lacks the Metal Toolchain. The first build failed on it.
- I haven't run upstream's tests yet. I'll run them before the first Phase 1 change, to have a baseline.


## 9. Decided during Phase 1

These replace what sections 2 to 7 say where they differ.

- **Regular iPhone:** the system's bottom tab bar and top toolbar buttons, no side rail.
- **Duo:** the reference's layout in both poses. The buttons under the clock and the tab capsule are the system's own toolbar items and `TabView`, which iOS stands in the strip. The drawer and the sidebar's frame are Quiet's; the list inside is a system `List`.
- **The Duo's `TabView` always spans the window** and its pages make room for the sidebar. iOS drops the tab bar from the strip when the tab view changes width.
- **Pages without a tab** (Library, Connectors, channels, spaces) hide the tab capsule on a Duo, as the reference does. This differs from the brief.
- **iPad:** the open layout with Quiet's own rail.
- **Upstream's orange is Quiet's blue** while Quiet is on, warnings included. Chart and avatar palettes keep theirs, and the full UI keeps its own accent.
- **Approvals** offer Allow once and Don't allow. Wider permissions stay in the full UI.

## 10. Decided during Phase 2

These replace what the sections above say where they differ. The rule for all of it: no change to Hermes or the
notifier plugin, so both can be updated freely. `HOST_CONTRACT.md` has the routes.

- **Suggested replies** are dashed buttons inside the agent's last bubble, as in Muse. A tap sends, a long press puts
  the text in the composer. They follow upstream's own switch, which is off until you turn it on.
- **Feed and Ideas** are each one daily scheduled job, made only when you ask. This closes gaps 1, 3 and 6. Pulse cards
  and Inbox reports still join the Feed, and Pulse suggestions join Ideas.
- **Likes and "Not interested"** are kept in the job's prompt. Inbox reports still have no like (gap 2).
- **Goals** nests a workstream's checklist. The two jobs behind Feed and Ideas are left out of it.
- **Spaces** are a list on this device: pages pinned from the Library.
- **Artifacts site**: the page list was read signed in on 2026-12-25.

Upstream tests that fail without any change of ours: five in `GuestAccessTests` use a fixed date and started failing
on 2026-12-25; `SessionPresentationCacheTests.testAStoreWithTheSameBytesIsntWrittenAgain` fails
now and then.

**Library's apps are covers:** a picture of the top of each page, taken on the device by opening the page the way a tap
would, one at a time and only while Library shows. Taken again when the page changes or after a week, once for light and
once for dark. The page's own icon stands beside the name and in the sidebar. Everything is kept in the app's caches.

## 11. Decided during Phase 3

- **Settings** is four things: your agent (name and picture), Voice, Connections and Notifications. Advanced holds
  every upstream setting and the switch to the full Conduit UI. Voice opens upstream's own Voice page, so the provider
  and its keys, consent and tests stay in one place.
- **Connections** is one switch for each thing from this iPhone, plus the artifacts site and the browser's address. The
  sidebar's Connectors page is the same list. A switch calls what upstream's page calls (`turnOnPhoneSync`,
  `updatePhoneSync`, `turnOnHealthSync`, `LocationSharingController.turnOn` and their opposites), with upstream's own
  consent sheet the first time and the question about deleting what was sent when it stops. "Details" opens upstream's
  page for the rest. A switch is off and can't be turned on when the host's plugin doesn't report the capability.
- **Share sheet** has no switch: it's always there, as upstream has it.
- **Notifications** can't be turned on while the relay is upstream's, since Apple wouldn't deliver through it to this
  app. The relay's address is on the same page.
- **Crash reports** aren't offered in Quiet. They go to upstream's developer, and this isn't their app.
- **Location Push** is behind `QUIET_LOCATION_PUSH` in `Config/Quiet.xcconfig`, off until Apple approves it: signing
  fails with an entitlement the team doesn't have. `QUIET_PUSH_ENVIRONMENT` says which of Apple's push servers the
  build's tokens belong to.
- **Steps in the chat** are one small line each and folded: a tool, a thought, a review, delegated work. A tap opens the
  whole of it in a sheet. Reviews were to be left out; they are one folded line now.
- **Works** (upstream's workstreams) run as they do in Conduit. The agent says one started, its card opens its chat, and
  the summary comes back to the main chat. A work's chat is pushed over the chat it was opened from, and Back or the
  edge swipe returns there. On an open Duo and an iPad the chat's own column slides, so the sidebar stays.
- **AppState keeps one open chat**, so the chat under a pushed one is a picture of itself until Back has finished
  (`QuietChatTrail`).
- **Agents:** the name at the top of the sidebar is a menu when Hermes has more than one. Holding the new chat button
  offers a chat with any of them. Both use upstream's own profile switch, so everything in Quiet follows.
- **Channels** moved from the sidebar to Settings, and show there only once Hermes has chats from other apps.
- **Contacts** can be the people you pick or everyone. The plugin keeps 200 people at most, so past that the people
  picked go first, then the fullest cards. Going back removes only the ones Quiet added.
- **Live Activities** are for work worth following. One starts as you leave the app while a reply is still going, if it
  has run 20 seconds, used three tools or is waiting for you. iOS lets an app start one only while it is on screen, so
  leaving a long task in its first seconds shows none; the notification at its end still comes. Works run in the
  plugin and never had one.
- **The icon** is upstream's Conduit mark as blue glass, `Config/QuietAppIcon.icon` (Icon Composer): on white, on black where the
  Home Screen's icons are dark. The Watch has the white one.

## 12. Decided during Phase 4

- **Performance:** `PERFORMANCE.md` has the numbers. Launch is as fast as upstream's, not faster; the saving is at rest.
  Hidden features start only from screens Quiet doesn't show, so no upstream service had to be gated.
- **The working dots** are moved by Core Animation. The system's symbol effect took 12% of a core while the agent works.
- **Updates from upstream:** `scripts/quiet-sync-upstream.sh`, run for real on 2026-12-25 against `4fef532b`. Its 13
  commits merged with no conflict and built.
- **Tests after that merge:** 12,852 of 12,855 passed and 2 were skipped. One voice memory test failed in the full run
  and passed alone. The five `GuestAccessTests` that had expired are fixed by upstream's own update.
- **A clean merge isn't proof.** The script also compares the `QUIET` marks before and after, and the tests still have
  to run.

## 13. After the first days on a phone

These replace what the sections above say where they differ.

- **The drawer** has a small model of its own (`QuietDrawer`), so opening it redraws only the sidebar and the card. The
  tab bar and the buttons stay in place beside it, faint and out of reach, as in Muse.
- **Pages reach the top edge.** The card's corners had been cut from the window's insets, 24 pt too low.
- **Chat text is 17 pt**, the system's own size, until another is picked. It was 19.
- **An agent's picture** always has a plain background, light or dark with the app, for pictures with none.
- **Face ID or Touch ID** isn't asked for unless it's turned on in Settings. That also takes the cover away from the
  app switcher.
- **Vibration** only as the agent starts to type its answer.
- **Feed and Ideas** are one list each for all the agents. Starting an idea that names another agent moves to that
  agent. Lists from when each agent had its own are gathered into one.
- **Feed items have pictures**: the one the agent names, else the one the linked page names for itself
  (`HOST_CONTRACT.md`).
- **Upkeep jobs stay out of the way.** A job that runs more than once an hour, or runs a script with no agent, isn't in
  Goals nor in the activity's Next. It's under Background, folded, at the end of the activity sheet. A job's menu moves
  it from one to the other, on this device.
- **MCP servers** are one list for all the agents, with a switch for each and one for all (`Conduit/Quiet/Servers/`).
  Skills, tools and plugins open upstream's page, for the agent in use.
- **The browser's password** is asked once in the app and kept in iCloud Keychain, for the person's other devices.
- **The browser is cropped to its window**, wherever it is on the server's screen and whatever that screen's size.
- **The browser's page takes the screen's shape**, also as it folds or turns, with a small plugin on the host
  (`host/hermes-plugin-conduit-quiet-browser`). Its last picture, out of focus, covers the change. noVNC's toolbar is gone.
- **The browser's buttons float** over the page and go after a few seconds; a tap anywhere brings them back. While in
  control that tap also reaches the page, so a button that has just appeared doesn't take presses for a moment. With
  VoiceOver or Switch Control they stay. A Duo keeps the clock and the way out in the strip at its side.
- **The browser can be opened only while the agent works in it**, since Hermes closes the page when the turn ends. A
  full screen that is open closes then by itself, or on Hand back if you're in control.
- **Activity** opens from the agent's picture only; the chat's toolbar has no button for it.
- **The keyboard opens by itself** on a text field, and has a button for the pages that can't tell.
- **Release builds compile file by file.** `PERFORMANCE.md` has the times.

## 14. The Mac

- **Mac Catalyst, in the Mac idiom,** not a second app: 238 of upstream's files use UIKit, and an AppKit port would have
  to follow each of its changes. A target of its own, so nothing about the phone's build changes.
- **The window** is a source list, the page and the agent as an inspector, with the system's toolbar. The floating face
  and the tab bar are the phone's: here the bot's face is the button that shows its panel. Text sizes, rows and the title
  are the Mac's own; the color is in the pages, as tiles and cards. The phone's larger type and floating panel were tried
  here and didn't feel like a Mac app.
- **The bot's panel opens its pages without a path.** A stack bound to a path inside the inspector ends the app when the
  chat's own stack is beside it. Without one, Catalyst opens the page across the window, with Back.
- **Settings and the browser have windows.** Settings is one window with pages at its side. The browser can stay beside the chat, so the chat still counts as being read.
- **In the browser, a Mac's keys go straight to the page.** Its buttons are in the toolbar and don't hide.
- **Side chats open in the main window only.** Upstream's separate chat windows draw its own interface.
- **Notifications and widgets are upstream's extensions,** built for the Mac. On a Mac an extension shares the app's own
  keychain group and an App Group that starts with the team's id, so `QuietAppIdentity` works both out.

## 15. After the Mac

- **Goals are what the agent is after:** its workstreams, and the goal a chat was given with `/goal`. Hermes reports a
  chat's goal only while that chat is live and has no list of them, so the last word on each is kept on the device. A
  scheduled job shows only when the person moves it there; the rest are under Scheduled in the activity sheet.
- **Settings sync through the host's `conduit-prefs`,** with upstream's own engine and no change to the plugin. What
  belongs to Quiet is in the default profile's map under `quiet.` keys: the theme, Library spaces, which jobs are goals,
  the Artifacts, browser and relay addresses, and suggested replies. Passwords and the contacts shared never go there. One
  switch turns this and upstream's sync on or off.
- **Hold to record** is upstream's voice message button, in the mic's place. Only holding it records; there is no dictating.
  It records from the touch on: the words' recognizer joins once it is ready and hears what was said before it.
- **The drawer opens by a swipe from anywhere on the page** (`QuietDrawerPan`). iOS's edge recognizer took only touches on
  the screen's rim. Scrolls, tables scrolled along, web pages, sliders, selections, recordings and pushed pages keep theirs.
- **New chat** is in the chat's toolbar, after the call. Holding it offers the other bots. Holding the bot's picture
  switches. The bots there are ticked rows: a menu drops the title of a section that holds an inline picker.
  A work's chat has no new chat button. On a Mac its Back is the page's own `backAction`: a Mac puts toolbar items after the title.
- **The unread dot** is laid over the sidebar button, on its rim. Inside a toolbar's glass iOS cuts it while the button is
  pressed, and the system's own badge is larger and always red. The button has its own glass, except in the Duo's strip,
  which only takes the system's: there the page draws the dot over it.
- **The last message stays over the keyboard.** Upstream holds a reply at its start, also as the keyboard covers its end. In
  Quiet, a chat whose end was on screen follows it up.
- **A picked chat shows at once.** The shell reads the app's state three times a second, so a pick is shown until that
  state catches up, and the newest page of the first side chats is read ahead (`QuietReadAhead`).
- **On a Mac** the sidebar has the phone's order, and the chat takes its new width in one step as a panel opens or closes.
- **Pages stay live beside the drawer.** Standing a picture in for each while the drawer moves was tried and measured: on a
  page with much to draw, taking the picture stops the app for 120 to 165 ms at every opening, and live pages cost 2. The
  lag seen on a Duo over such a chat doesn't show in the simulator, so its cause has to be recorded on the phone.
- **A chat keeps its place as it opens.** The replies suggested under a message are kept while the app runs, and the
  header's second line grows over the chat instead of pushing it.
- **A link to an artifact opens as it does in the Library.** The site writes its own public address into every link,
  whichever address the app reads it through. So the names it uses for itself are learned from its list, never typed in or
  written in code, and a link to any of them opens at the address in Settings. In a message the bare address reads as the
  app's name, and its card has the app's mark.
- **One kind of row for the bot's settings,** the same behind its face and under Settings: the system's grouped rows, for
  the model, thinking, speed and asking first as well.
- **A new bot is made by upstream's own call,** `createBot`, with what Hermes already takes: a face or a photo, a name,
  what it is for, a model, and whose settings to copy. It is offered in the bot's name menu, in Settings and in the Mac's
  Bot menu, only while Hermes keeps more than one bot. Then Quiet moves to it, and it says hello if a model is ready.
- **The left of two apps on a Duo** has its buttons on the side the drawer opens from. Its window reports no margin there,
  since the clock is with the other app; only the views inside the bars do. So the strip is measured there, and the
  drawer opens beside it.
- **Models have names.** Hermes lists most of them by id alone, so where it sends no name one is read off the id: "Claude
  Opus 4.5" for `claude-opus-4-5`. The id itself is always beneath, and search finds either.
- **"Bot" is the word** in everything Quiet says, as in upstream. The code still says agent, and so do the instructions
  sent to Hermes and the names things are stored under.
- **Settings changes bots too:** the bot in use, Change bot when there are others, and New bot. Its page stays open: the
  checkmark moves once Hermes has changed over, or a line says why it couldn't. New bot does go to the chat, to say hello.
- The menu's swipe asks for a finger that clearly goes sideways, and over a space the page keeps only what it can
  scroll or drag itself (`QuietPanStart`). A chat picked in the menu starts opening once the menu has mostly slid away.
  A page drawn for the first time then starts at the card's edge and slides back with it.
- Lists: markers in the words' color, each nested one under its parent's first letter (`QuietListIndent`), from the
  right in right-to-left text (`QuietTextSide`). Links in the words' color over a dotted line, in the feed too. Neither depends on which
  text engine draws them, so touching or dragging a message moves nothing.
- Sheets close with an X, always the button at the corner; forms keep Cancel and Save. A sheet gets its buttons once it is
  on screen (`QuietSheetToolbar`): iOS showed them in the bar of the page behind for a moment. A new chat opens with the keyboard up; on a Mac every chat opens
  with the cursor in its field.
- Setup has no Join as guest: shared bots are hidden here.

## 16. After a day on a Mac with a real Hermes

Found by sending messages and switching chats on the Mac app against a real Hermes, with its window recorded thirty times
a second.

- **A reply ends where it stood.** The line over a reply was 34 pt high while it worked and 28 once it had, so the reply
  moved up 6 pt as it ended. Both are one height now. The reply's bubble is as wide as its words while it is written too:
  a short one filled the row and then shrank.
- **On a Mac a sent message stops at the top, alone.** Upstream leaves a line of the message before it in sight above; under
  a Mac's toolbar it stops a row's gap from the top. A chat's first message stays where it is. The room under it is laid out in the pass that adds the
  message, so a short move isn't drawn in two steps. On a phone the messages before it pass behind the bot's face, in sight,
  as they do in Muse, and the sent one keeps upstream's gap, which clears the two lines under the bot's name.
- **The main chat opens at once.** Opening it asked Hermes where it is and hid the chat until the answer, about 0.4 s of
  empty page each time. The last answer is kept (`QuietMainChatLookup`) and used at once; Hermes is still asked, and the chat
  is opened again only if the answer changed. Where there is no answer yet, the chat left stays in sight for up to 0.7 s
  (`QuietLeftChatHold`) and is hidden under upstream's status only past that.
- **A side chat's name doesn't blink.** Between the click and the chat's own row, the title fell back to the bot's name.
- **The Mac's toolbar keeps its buttons.** The call button was taken out and put back whenever it could or couldn't be used,
  which blinked at every message; it now stays, never disabled, and draws itself dimmed (`QuietMacToolbar`). A page opened
  from the bot's panel is a sheet: pushed, it took the chat's place, and on the way back the toolbar lost the bot's button
  with no other way to close the panel.
- **The Bot menu is back.** The menu bar leaves out a whole menu when one of its items is named like an item elsewhere, and
  the bots' names were in New Chat With and in Bot. An unseen character tells them apart.
- **Mac Settings.** Voice is a page of its own, without a Back to all of upstream's settings. Connections keeps its own open
  page, which goes with it. The Context sheet has an X.
- **Not changed:** opening a chat still takes 0.25 to 0.35 s of the main thread, spread over SwiftUI building the rows
  (about 22,000 updates, no single cause). The row in the sidebar and the title change first, so the click answers at once.
  SwiftUI's "misplaced navigationDestination" warnings are logged as a Settings page with a pushed page is left; every link
  was clicked and works. `onChange(of: ReceiverData)` is the system's own scroll edge effect.

## 17. The same day on the Duo, both screens

Found on the real Duo through Device Hub and iPhone Mirroring, and in the simulators with the on-screen keyboard.

- **A send leaves the field in place.** Upstream makes the field anew at every send, to stop late callbacks reaching the
  wrong draft. The field with the keyboard was taken away under it: the keyboard went in one frame, or went and came back
  within a quarter of a second where it stays (a hardware keyboard, Device Hub). Quiet keys the field by its chat instead
  (`quietFieldIdentity`); the token upstream guards with still turns at every send.
- **On a phone the keyboard goes once the message is in the chat.** Going at the tap, the chat followed the keyboard down
  and then went up after the message, about 0.3 s later. Now the message is drawn and stops under the bot's name first,
  and stays there while the keyboard leaves. Over a keyboard the screen is short enough to make one line a "tall" message, which
  stops by its foot: the stop is worked out for the screen without the keyboard, so it doesn't change as it goes.
- **"Sending…" only for a slow send** (`QuietPatient`): shown for a quarter of a second at every send, it made the field a
  line taller and shorter each time. The suggested replies don't come back between the field emptying and the message.
- **A chat picked in the menu:** the menu slid off the chat left, which stood for a moment before the one picked took its
  place. The one left isn't drawn meanwhile (`QuietComingChat`), the name over the page is the new one's from the tap, and
  the chat opens 200 ms after the tap instead of 280. New Chat takes the old messages away at the tap and shows the empty
  page at once, where it waited a third of a second for Hermes to make the chat.
- **Measured on the Duo** (Time Profiler over typing, a send, a long reply, the menu, Feed, Ideas and two chat switches):
  no stall of 250 ms or more; the main thread used 6.3 s of 77 s. A long reply's text was measured twice at every word
  to hug its width; one over 600 bytes fills the row and is measured once.
- **New Chat's keyboard comes at the tap.** Upstream focuses the field once Hermes has made the chat, a third of a second
  later, and has the composer off until then, which sends a keyboard that is up away and brings it back. At the tap the
  field takes the keyboard, turns to the new chat's own words (the old chat keeps its draft) and stays on while the chat is
  made; what is typed meanwhile goes with it, as upstream carries a New Chat's draft into its chat (`QuietComingChat`).
  Opening the menu lets go of the keyboard for good.
- **The lines over a reply are 28 pt**, working or done: at 34 the tool calls stood too far apart.

## 18. A dot on another bot, for a reason

- **Read on one device, read on all.** Upstream keeps how far a bot's main chat was read on each device, so one read on the
  phone kept its dot on the Mac. It goes with Quiet's settings now, a key for each bot (`QuietBotReads`).
- **An old notification doesn't call.** One from another bot's side chat lit the bot until Notification Center let it go. It
  stops once that bot was opened after it came.
- **The Mac's menu marks the bot** the dot is about, as the phone's did.
- **The browser's password** goes through iCloud Keychain, never through Hermes: the plugin keeps the settings as plain text.

## 19. A send is one move

Checked against a recording of Claude's own app, which Matan sent as the mark to reach: there the keyboard drops and the
message rises together in about a quarter of a second, and nothing of the exchange before stays in sight.

- **What was wrong.** The message did stop at the same place every time, but that place was 37 pt under the bot's name, and
  the header hides nothing: after a short message the whole bubble before it stood in the gap, so the one sent looked left
  in the middle. And the send came in steps: the chat went up for "typing", up again for the message, then moved to the
  top, and the keyboard left half a second later.
- **Now** the keyboard goes at the tap, as upstream's does. The chat keeps still under it until the message is in it
  (`quietWaitsForSentMessage`; `quietStillRoom` keeps UIKit from taking the chat down with the keyboard), and then one move
  takes the message to the top, on the keyboard's own curve (`QuietGlide`, the transcript's own frame by frame: UIKit's
  animated scroll has another curve and was cut short by the insets changing under it). A send that brings no message
  gives up the wait after 0.7 s.
- **The stop is 16 pt under the bot's name** on a phone. What shows above it is behind the header, which Matan said is fine.
- **A message is tall from half the screen on**, not a third: seven lines lost their first under the bot's name.
- **The empty chat reads the keyboard**, it doesn't wait to hear of it (`QuietKeyboard`): New Chat brings the page up with
  the keyboard already there, and on a Duo the picture stood under the bot's name.
- **Hermes' "Provider fallback" note isn't a headline.** Pulse took it for an item's title when another model answered. The
  words under it open the item. Words Pulse cut short ("...") can't be made longer here: Show in chat opens where they came
  from.

## 20. After the QA sweep of 2026-12-31

Six testers used the iPhone, the Duo, the Mac and the Watch against the real Hermes. What changed, by what they found.

- **A page the person chose stays.** Upstream says "show the chat" by uncovering it, at the end of things that take a
  while: a bot switch, New Chat with another bot, a link's chat, Back from a work. One that was on its way when the person
  went to the Feed pulled them back to the chat seconds later. Now what was already on its way opens under the page, and
  only something asked for after it brings the chat (`QuietUncoverRule`, `QuietPlaceGuard`). A launch by a link or a
  notification stays on its chat when the bots arrive after it.
- **The host's notes for the bot aren't read to the person.** A report of the Feed's or the ideas' own job in a bot's chat
  is one line that opens its page, not a card of JSON, and the job's delivery is put back to `local` once. A work's second
  result note, written after the person read the result ("The user read the full result in its chat. Outcome: …"), is one
  line with the outcome behind it, and draws no second card. A run is known as the Feed's or the ideas' by its job's id,
  kept on the device, before Hermes' list of jobs is read.
- **The header and the composer hide what scrolls under them.** *Taken back by the owner, see §23.* This replaced §19's "what shows above it is behind the
  header": the face, the name, the button to the latest message and the composer stood on readable words, a picture and
  table cells. The chat now goes behind the page's own color there and fades out at the edge (`QuietVeil`). A sent message
  stops 26 pt under the name, clear of the name's second line and the fade.
- **A sent message that fits the screen stops by its head**, however tall, with 88 pt kept for the reply's first lines.
  Only one that doesn't fit stops by its foot, at half the screen on a phone and a third on a Mac as before. A picture or
  a dozen lines had stopped by the foot with the start under the bot's face.
- **A Duo's short strip keeps every control.** *The menu is §23's now.* Over a keyboard with a Live Activity in it, iOS folds the strip's buttons
  into its own "More" menu, and leaves out a button that is a picture with no name: only New chat was left. The sidebar
  and the call button carry their names now, so the menu lists all three. Asking iOS to keep the sidebar button in the
  strip (`visibilityPriority`) changed nothing there: it folds all of them or none.
- **The face moves aside for the bar's buttons.** On an open Duo held upright each Live Activity pushes the bar's trailing
  buttons further in, onto the face in the middle. The system builds those buttons itself and nothing put inside one
  reports where it is, so the bar is asked (`QuietBarButtons`), as the app comes forward and as the page is laid out.
- **A launch is one step.** The last side chat stays out of sight until the launch has settled on the main chat, so it
  no longer shows for a moment first. A chat on its way is waited for until it is open or Hermes made none, not for 0.9 s
  by a clock. An empty chat's invitation and "No saved copy" don't show for a chat that is still coming.
- **Hermes out of reach says so.** The composer and the banner say "Can't reach Hermes", Sign In is offered only where no
  sign-in is kept, and after a launch that found no Hermes the app asks its address now and then and reconnects by itself.
- **The Mac's window resizes.** It came up with its smallest and largest size both set to the size it was left at. Typed
  letters go to the message field from anywhere in the chat, ⌘C copies a selection across a reply's blocks, and the menus
  bring the window back after ⌘W. The app is named Conduit Quiet in its menus.
- **The Watch keeps its place.** A call's screen took the faces' place, and when it closed the Watch was on the first
  bot: the open chat and the bot chosen are kept outside the view, the bot for the next launch too. Errors, "Working on
  it…" and a reply's end scroll clear of the buttons, which have a ground behind them and look off while they are. A
  message that didn't go stays, marked not sent. A reply cut at 1,600 characters says the rest is on the iPhone.
- **Notes Hermes keeps as one row are read one by one.** Notes that came one after another are stored as a single row,
  so after a reload a work's result ended, under "Show all", with the note written for the bot and the job's report as
  JSON. Each note in such a row is drawn as it is alone (`QuietHostNotes`).


## 21. After the review of the QA fixes

A read of §20's commits found what six of them had broken or left open, and the checks that followed found two more. What
changed.

- **A New Chat that doesn't start shows the chat again at once.** With Hermes out of reach, a bot switch under way or a
  call in the way, upstream starts nothing and says so nowhere: the open chat stayed hidden and the field held for the 20 s
  of §20's backstop. The shell asks at the tap whether anything is making a chat, and every quarter second after, since
  not all of upstream's marks announce their changes (`QuietComingChat.askKeyboard`, `quietNewChatIsUnderWay`). A New Chat
  that came keeps its field for its first half second, as meant.
- **A launch's cover ends with the main chat, not a clock.** This replaces §20's three seconds. The cover over the side
  chat ended when the main chat's own open began, which counted as a route elsewhere, or when the clock ran out: on a
  connection that took as long, the side chat showed for half a second first. It ends when the main chat is open or
  nothing opens it any more. A launch that can't reach Hermes and has no main chat on its way shows its saved copy at
  once; one that has a main chat's copy coming waits for that, so offline too a launch is one chat.
  One clock was left, for a launch that waits for the list of bots, and it ran out on a slow connection: it runs only
  while nobody can say what comes, and a minute is the most for all of it (`QuietLaunchCover`, whose cases are in
  TESTING.md). Without Hermes and without the main chat saved, the banner says that is why another chat is there.
- **Asking after Hermes slows down.** The wait before the next look is kept for as long as Hermes stays out of reach:
  five seconds growing to thirty between looks at the address, and doubling from a minute to five after each try that
  something answered and Hermes wasn't behind (`QuietReconnectPace`). A gateway's 5xx is no answer. Quiet's own tries
  change nothing on screen until one connects. The banner leaves Sign In out only when the way to Hermes is all that is
  wrong (no route, refused, timed out, no network); refused by what stands in front of it, it offers Sign In again.
- **Only `bot-chat` is taken out of a list job's delivery.** This narrows §20's "put back to `local`". Hermes reads
  `deliver` as a list (cron/scheduler_delivery.py): `bot-chat` writes the run into the chat beside `local` too, and
  a platform such as Telegram doesn't. The target that writes into the chat is removed and the rest is left as the person set it.
- **The page the person chose is each shell's own.** One page was kept for the whole app: a Mac's window closed on the
  Feed and opened again, or the shell after a sign-out, starts on the chat while the guard went on saying Feed
  (`QuietPlaces`).
- **A Mac's letters really reach the message field.** §20 says they do. They didn't: the stop for a key no view took was
  on Conduit's app delegate, and SwiftUI's own delegate ends the chain before it. A view in the main window holds the keys
  while no field does (`QuietMacKeyCatcher`), and gives them to the chat only with nothing presented over the window.
- **Nothing is touched through the veil**, whose solid part takes the touch, and a sent message's stop under the header
  grows with the text as the veil does. *The veil is gone, see §23. The stop still grows with the text.*
- **The Watch taps once for a reply.** The iPhone marks what the bot says on its way to more work (`isAside`), and only a
  reply taps the wrist. A chat opened before the iPhone's bots arrive stays open.
- **New Bot opens on a Mac.** A sheet over the Mac's main window has no AppState in its environment, and the sheet that
  reads it there closed the app. The window's sheets are handed it. Why the environment stops at the sheet wasn't found.

## 22. The rest of the sweep (2027-01-01)

What §20 and §21 had left open, traced and mostly fixed. What was decided on the way.

- **A launch opens at the end; a chat left in this sitting comes back where it was.** Upstream keeps one place for a
  launch to restore, so a Mac opened partway up, and a chat left scrolled up came back at its end. The place is kept in
  memory for each chat, until the app is closed (`QuietReadingPlaces`). The bot's main chat is the one a launch comes back to.
- **A chat shows once it stands still.** Rows open at guessed heights and are measured a moment later. The page is clear
  for that moment, 0.7 s at most (`QuietChatSettle`), and news in the chat is then reached in one move.
- **Hermes gone quiet is said, and a cut turn isn't called finished.** "Can't connect. Trying again." stands in the field
  from the first failed tries; the turn goes on "Working for…" until Hermes says what became of it (`QuietCutTurn`).
- **An iPhone is portrait alone in Info.plist.** One held sideways at launch was started sideways and spun upright. The
  viewers still turn: the app delegate's answer is what lets them. A Duo's cover does go by the list, so it asks
  `QuietDuoTurning`, which says yes from the first time the phone is turned after a launch.
- **The cover's strip has one glass for its buttons**, which needs less room. *Taken back by the owner, see §23.* With a
  Live Activity in the strip and the keyboard up about 115 points are left, and three of the system's buttons need about 150: iOS shows the sidebar's and
  puts Call and New chat in its "…" menu. Nothing an app can say keeps all three out there.
- **The Library and Connectors stand without the tab bar** on a phone, as on a Duo: with it, Feed looked chosen.
- **A Mac says Mac.** The wording is a table of its own put over upstream's in the built app, in every language, so
  upstream's catalogs merge untouched.
- **Quit ends a Mac's app.** The system kept it alive as a background app with no window. A push still starts it.
- **A Mac takes a dropped file anywhere on its page.** What lay under the pointer decided whether SwiftUI gave the drop to
  anyone. A clear view over the page answers a drag's hit test, and nothing else's (`QuietMacDropShield`). It knows one by
  UIKit's private event name: if that changes, a drop works on the field alone again.
- **A search finds what was said.** What tools returned, a subagent's chat and a job's prompt are left out.
- **Notes for the bot are not shown to the person**: the note that says whom an @mention means, and the rule under a
  handoff. Hermes may keep a person's message inside the job report before it; it gets its bubble back where its start can
  be told (after a JSON list, or at a file or recording), and not after a report in prose.
- **The Watch keeps each bot's chat**, until the iPhone is signed out, and shows it while it waits. It keeps the faces
  for six hours before asking again.
- **Left alone.** A Mac's first frame is an iPad's window for up to half a second: AppKit shows the window before any of the
  app's code can reach it. One Watch control that can't find its intent takes the widget extension down inside WidgetKit;
  seen on a fresh simulator only.

## 23. After the second review (2027-01-01)

Two decisions of the owner's first. They reverse parts of §20 and §22, and aren't to be done again.

- **The chat shows through behind the composer and the bot's face.** §20 put the page's own color there (`QuietVeil`).
  It hid too much of the chat. The look is the system's again: its soft edge, with the chat going on behind the glass,
  on a phone, a Duo and a Mac. What §20 added beside it stays: a sent message that fits stops with its first line clear of
  the name at every text size (`QuietHeaderRoom`), and the face moves aside for the bar's buttons.
- **The Duo cover's buttons stand apart.** Sidebar, call and New chat are three round buttons, each in its own glass. One
  glass for all of them (§22) is gone. Only where iOS has no room for them, over a keyboard with a Live Activity in
  it, do they fold, and then its "…" menu lists all three by name. iOS folds them all or none, so there is no
  half-way. They come back as soon as there is room.
  *Since 2 January there are two over the keyboard: the sidebar's, and "…" with Call and New chat.* The owner asked for it, since
  two fit. iOS folds two of its own as well, so the page draws them where iOS's first stood (`QuietWatchesStrip`), and the
  toolbar has none meanwhile. With no Live Activity three fit, and stay. The call button is called Call everywhere.
  The menu lists a button only if the system can name it. A `Label` names it, but the system then draws it its own way:
  smaller, and with no place to put the unread dot. So the page draws the button, and its name for the menu is set on the
  bar's item (`QuietBarMenuEntry`), again after each update, since SwiftUI takes it off.

Then what the review found.

- **Nothing is pressed where a bar covers it.** With the rows in sight again behind the bars, Allow could be pressed
  under the tabs, and in the older builds too. A row takes a touch only between the header and the field (`QuietRowTap`).
- **A file in a report is the report's, unless Hermes read it for the person.** §22 split a report at the first file or
  recording, so a job that delivers a file had its last words drawn as the person's. Their message begins where a line names
  something Hermes then describes: a file with its type and size, or a recording with its words.
- **Only a tap on a row's words closes the keyboard.** A field in a card, its buttons and its links keep their touches.
- **Search keeps a chat the host found by a tool's output, by its title alone.** This narrows §22. Hermes answers with one
  message for each chat, its best match. When that one is a tool's, the word may have been said there as well, and
  leaving the chat out lost it. The tool's words are still not shown.
- **The Mac's drop leaves alone what isn't the chat's**: the app's own drags, a field, and a page with places of its own for
  a file (`QuietMacDropRule`).
- **A new chat's first message shows at once.** The wait for rows to stand still is for a chat that opens, not for one that
  is begun.
- **Quit waits for a message on its way**, for half a minute at most. The window is gone by then, so nobody waits on it, and
  what hasn't gone comes back as a draft.
- **A voice message begun hands-free has Send beside Stop.** Asked for by the owner. From the Lock Screen, Control Center,
  the Action button or a complication there is no finger to lift, so sending took two taps: Stop, then Send. Send ends the
  recording and sends it once, by the rules of a held one. Stop still keeps it to hear first.
- **A main chat gone from the host is forgotten**, a tool without a duration counts as work until the next step, the bot
  tapped last is the one called, a connection that comes back late still asks about the Lock Screen's turns, and the Watch keeps
  nothing of an account that was signed out while it waited.

## 24. Cards that ask, and email (2027-01-01)

Two wishes of the owner's: interactive cards in the chat, like those in HQ's app, and email the agent writes and only the
owner sends. HQ gave the ideas; its design, names and text were not used.

**Cards**

- **One engine.** Upstream's cards do all of it already, so Quiet gives them its look and adds no type and no tool.
- **A card is a bubble of the chat**, with the chat's color, corners and margins. Inside a reply's own bubble it keeps
  upstream's surface, to stand out from it.
- **An answered card becomes one line, and opens again.** Only cards that ask for a decision do: a comparison, or a
  composed card with a button for Hermes or two to answer with. What is there to be read or played with stays.
- **The answer is read from the chat, not kept.** A button sends a message, and that message below the card is the answer.
  It survives a relaunch, and every device shows it, with no change to the host. The last one counts, so Undo is: open it,
  tap the other.
- **A comparison is a list**, each option with its first facts, and everything else in a sheet with Choose. Upstream's columns
  were cut off at the edge of an iPhone. Choose sends "Option · Title" and no more, and the sheet says so: nothing is bought or
  booked by a card.
- **A question** shows Hermes' "(Recommended)" as a tag, and always has Something else… for words of one's own.
- **An approval says Allow once**, since once is what it means, and is a line with the command in it afterwards.
- **A card of words reads from the side of its title.** In Hebrew its table, its buttons and its options too.
- **Proactive boards stay in All settings > Chat.** The agent draws one when asked, or when an answer is hard to read
  without; that switch lets it do so more often.
- What each idea became: options to compare, `comparison`; an order with its total, and a check-in, `composed`; a question,
  Hermes' clarify; an approval, Hermes' own; a draft email, a card of Quiet's.

**Cards in the Feed**

- **An item shows more and says less.** It can hold one of the chat's cards, and then its words are one short sentence. The
  daily prompt says when, and gives the shapes. It asks for none where an item is a single thought.
- **To look at, not to answer.** The Feed has no chat behind an item, so a card there has no button for Hermes. Discuss
  starts a chat with what the card says in it. A comparison's options still open, without Choose.
- **On the Feed's own warm color**, as Pulse's cards there are.
- **Pictures come from the page an item names.** The agent was asked for a picture's address, which it almost never sees.
  Now it gives the page, and the app finds the picture there. The item has a button that opens the page.

**Email**

- **The agent can't send, and the app sends only what was on the screen.** The plugin has one tool, for drafts. The password
  is in the device's Keychain. So a misled agent with a shell has nothing of the app's to send with. It may have something of
  Himalaya's: `HOST_CONTRACT.md` says what, and how to close it.
- **Plugin and not a card of upstream's.** A composed card could show an email, but it carries no files, cuts long text, has no
  versions and no turn between devices. The draft's own route has all four.
- **Nothing that isn't encrypted and checked is spoken to.** With STARTTLS the server's certificate is checked before the
  app says anything but hello.
- **Sent once.** A device takes the turn on the host, writes down how far it is before the last line goes, and never tries
  again by itself. If the answer is lost, the card says the email may have been sent, and only the owner can send it again.
- **A draft changed since is another draft.** It has to be shown before it can be sent. A long one has to be opened to its end.
- **The agent hears the outcome as the owner's message**, such as "I sent the email “…” to …". The subject in it is the
  agent's, so it is kept short and can't close its own quotes.
- **Send is in the chat's card alone.** A notification, the Watch, a widget and a call have none.
- **Each device is set up for itself.** The password never leaves it. Face ID or Touch ID before Send is there, off.
- **Plain text**, with the same words as HTML only where there is right-to-left writing, for the apps that would show it from
  the left.
- **Replies fit Himalaya**, which the owner reads mail with. It stays the reader, and the app has no mailbox.
- **iCloud only on the screen.** The sending part takes any server with TLS.

**After the review (2027-01-02)**

- **An outcome belongs to the chat Send was tapped in.** It is kept on the device with that chat's dashboard, profile and id,
  and said once, when that chat is open and its composer is empty. Until then nobody hears it: another chat's agent never
  learns who was written to.
- **A file is what it really is.** The plugin follows a link first, names the copy by what it ends at, and refuses what
  Hermes' own file tools refuse. The card shows each file's kind, opens it, and warns when a picture or a PDF has something
  else in it.
- **A quote is a letter.** ד"ר, בע"מ and דו"ח are everyday Hebrew, so names, subjects and file names keep it. In the message to
  the agent a subject still can't close its own quotes: only one between two Hebrew letters stays.
- **It did arrive** is the second way out of "This may have been sent". It is the owner's word, so any of their devices can say it.
- **More than six people in a field fold**, and Show all stands in Send's place until they were shown, as for a long text.
- **The password stays until Remove**, also after signing out of Hermes, and Settings says so. On a Mac it is in a Keychain
  group of the app's alone, apart from the one the widgets and notifications share for the sign-in.
- **The plugin wasn't offered until it was published.** `mailIsPublished` is the switch, on since version 0.2.1, and `mailCommit` beside
  it is what gets installed. A build without either shows how to put the plugin there by hand.
- **A prompt edited by hand is the owner's.** `HOST_CONTRACT.md` says what is kept and when the app's is only offered.
- **A card answered in words that don't name it**, such as "Yes", counts only as the next thing said.

**After the second review (2027-01-02)**

- **The turn to send follows the sender, not a clock.** A send of more than ten minutes read as "may have been sent", and the
  other device could send it again. Now the sender says every 30 seconds that it is at it, and needs the host's yes right
  before the last line. Whoever lost the turn stops there.
- **A draft is its chat's**, in the tool and in every route. A chat that was compacted or opened again is the same chat. A side
  task and the chat it works for see each other's drafts, since its card comes up there, and the card says where it was begun.
  A branch is another chat. Where Hermes' store can't say, nobody gets it.
- **The bot and the dashboard each need the plugin.** For a bot with its own profile those are two folders. Settings asks both
  and shows only the lines that are missing.
- **Two cards that could say the same.** An answer nobody can place is given to neither: both stay open. The device it was
  tapped on remembers the tap, as a hash and nothing of the chat, and shows the right card answered over a relaunch too. On
  another device both stay open.
- **A card sends one answer at a time**, whichever button it is. One that didn't arrive can be tapped again at once.

**After the plugin's own review (2027-01-02)**

Two reviews of the plugin alone, before it goes on a server. Version 0.2.0 is what came of them.

- **The hook reads a command once, from front to back.** Its patterns could go back over one again and again, and a line of
  sixty backslashes stopped the whole gateway. It now has no pattern that does, reads 20,000 characters, and lets through
  what it can't read or fails at: it is a rail, and the agent's other work is worth more than it.
- **A draft says where it takes files from**, and no to the rest. The list of what it may not take missed the SSH keys and
  Himalaya's own settings, and would always have missed something. `HOST_CONTRACT.md` has the rule. `/tmp` isn't in it: everyone's
  files are there.
- **From a sandbox nothing is taken.** Hermes has no way for a plugin to read a file in one that is sure to be that file. Taking the
  host's file of the same name, as it did, was worse than a no.
- **What was settled goes soon**: the files after a day, the text after a week. What waits keeps 30 days.
- **Sent is the word of the device that sent**, or the owner's own "It did arrive". A draft nobody took a turn for can't be
  made sent.
- **The same hidden characters are refused on the host as in the app**, and a name that shows another address too. The app
  still checks for itself: it doesn't believe the host.
- **The draft isn't signed by what it says.** One review asked that the turn be given for a hash of the content. The app sends its own
  copy of what it showed and nothing it reads later, so a hash would check the host against itself.
- **Hermes' installer reads the plugin too**, and refuses one that looks as if it went for keys. It did at first, for a list that named
  files not to take. What is refused is now said without naming more than it must.

**After the two checks of that (2027-01-02)**

Version 0.2.1. The same two reviewers read it again.

- **One rule for what doesn't show, by what it does and not by a list.** 1,607 characters went along inside one word as
  shapes of a letter. A character that only changes its neighbor now stays where it has something to change, once; what draws
  nothing goes, and is counted. The app's word counts, since it sends what it showed. Both are held to one file of examples.
- **The ids before the answered email are not sent.** Twenty of them, seen by nobody, had room for pages. Mail joins an answer by the
  one id, which the card now shows.
- **The home folder is not a place to take files from.** What lies loose in it is anything. Documents, Downloads and the like are
  what people send from.
- **The app installs one commit**, `mailCommit`, and says before the tap what it is, where it is from and what it may do.
- **The clock stays as it is.** One set years ahead lets go of every draft at the next use. Whoever can set it has the computer, and
  a host that was off for a year looks just the same.
- **What was set aside counts towards the 300 MB**, or a store that is damaged again and again would fill the disk. The README
  says how to clear it.

## 25. Quick Chat and the menu bar (2027-01-01)

Asked for by the owner: a small input over any app, opened by a hot key, and the main bot's chat under an icon in the
menu bar.

- **AppKit is in a bundle of its own, `QuietMacKit`.** A Catalyst app can't name a status item, a panel or a hot key. The
  bundle is copied into the app's PlugIns, signed with it and loaded as the app starts; what crosses is JSON both sides
  compile (`Conduit/Quiet/Mac/Kit/`). Without it the app runs as it did, and Settings leaves both out. Nothing
  private is used.
- **The panels never open a chat.** AppState has one open chat, and it is the main window's. A panel follows its chat as
  upstream's pane and chat windows do: a copy with its own rows and turn (`BackgroundChat`, held in `windowChatIDs`), and a
  send that names the chat by its id (`KeptComposerChat`). So neither changes what the main window shows, nor the reverse,
  and the same chat can be in both. Taking the open chat over while the main window is closed was turned down: the
  window would come back on another chat.
- **Each panel has its own bot**, Hermes' main one until another is picked from the bot's picture. It is kept per panel and per
  Hermes, and never changes the main window's bot. Only "Open in Conduit" goes there. A bot that is gone gives way to the
  main one and says so; one out of reach does for that opening alone.
- **A message goes to the bot that was on the panel as Return was pressed, or nowhere.** In the menu bar's window the name,
  the rows and the field come from one value: while a switch is under way there is no field. §26 has the rule.
- **Quick Chat is AppKit's alone, the menu bar's window is the app's own.** A panel that doesn't activate its app takes the
  keys and leaves the app in front there, over a full screen too. SwiftUI can't be loaded in the bundle, and a scene's
  window gets no keys without its app in front, so Quick Chat draws its answer with the system's text. The
  menu bar's window needs the real transcript and composer: it is a scene, carried by such a panel, and its app comes to
  the front for it. The main window stays where it was, and the app before is in front again after Esc or the icon.
- **An app that was never in front may not put itself there** (the system's log: "activation count being 0"). Opened at login
  it is one, so the first click on the icon opens the app once more, as the Dock does.
- **Quick Chat stands at the bottom center** (the owner's choice, after the upper part of the screen was tried). The answer
  is over the field and grows upward, so what is typed never moves.
- **The hot key is ⌥⇧Space.** ⌥Space is another assistant's, ⌃Space and ⌃⌥Space change the input source, ⌘Space is Spotlight and
  ⇧⌘Space a password manager's. It is a key's place, not a letter, so it works in any layout, and needs no permission
  (`RegisterEventHotKey`). A clash with the system's own keys is found, and so is a key another app holds for itself
  alone. Two apps that share a key can't tell: Settings says so.
- **A screenshot is picked in the system's own picker**, so Conduit asks for no leave to record the screen and sees that one
  window or display alone. The picture is a stream's first frame: `SCScreenshotManager` asks for that leave all the same.
  The composer's + has it too, in every window of the Mac app.
- **Closed windows don't stop it.** The app stays for its icon and its key. It isn't said to be in front for them, which would
  mark the main window's chat read: a panel holds the line as a shortcut's run does, and with every window closed the
  bots are read again each three minutes or so, for the icon alone. Quit takes the icon and the key away at once.
- **A click in a file chooser isn't a click elsewhere.** In a sandboxed app the system draws the chooser from a process of
  its own, so the click looks like another app's, and it took the menu bar's window away with the file.
- **With the menu bar's window made and hidden, UIKit counts it as the app's window**, and a click in the Dock brought
  none. The bundle hears that click itself. The window has no default size either: SwiftUI set it again over the kit's.
- **A file goes to the chat of the window it is dropped on.** There was one drop target for the app, and the window drawn last
  would have had it.

## 26. After the review of the Mac's panels (2027-01-02)

- **All a panel holds has one owner: a bot, on one Hermes, for one sign-in there** (`QuietKitOwner`). The words in the field, the
  files, a question and its answer, a message that didn't go and a side chat each carry it, and it crosses to the bundle
  and back with everything that is done there. A name alone wasn't enough: two Hermes can each have a bot called the same,
  a bot can go while someone types for it, and the list can come late. What no longer fits the panel's owner sends
  nothing. Its words stay with the one they were for, the field turns to the new owner's, and a line says where they
  wait. A sign-out takes them all.
- **Unsent words are kept with the app's other drafts** (`ComposerDraftStore`), under a name of the panel's own. So they go at a
  sign-out as those do, and neither the main window's field nor another device has them. Words typed in a panel for a bot
  aren't put in the main window for the same reason: two fields for one chat would take turns overwriting one draft.
- **A lost confirmation isn't a failure.** When the connection goes as a message is sent, Hermes may have it. The panel says
  "It may have gone. Check the chat." and doesn't offer the words. Once it is connected again it reads the chat: the
  message is there, and its answer shows, or it isn't, with nothing running or waiting, and the words come back with a
  line that says so. A side chat made for it is kept either way, so a second try never makes a second chat. It reads from
  Hermes, always: the main window can stand on the same chat with rows from before the line went, and by those a message
  that had arrived looked lost. So a panel takes its rows from the main window only until the first drop.
- **The menu bar window's field is made anew for a chat read again** (`QuietMenuField`). A composer listens to the copy it was made with,
  and after a drop that one is no longer the chat: words given back never came into the field. The next field comes only
  once the last has gone, since each puts its words away as it goes.
- **The answer is the one to this message.** It was the answer under the last message with the same words, which for "ok" is
  often an old one. The panel notes what the chat held as the message went, and reads only what came after. A message
  that waits behind a running reply shows nothing of that reply, and one that steers it shows what is said from there on.
- **A bot with no chat yet gets one from its first message**, made as the main window makes it, without opening it there.
  Opening the menu bar's window on such a bot makes it too. Opening Quick Chat doesn't.
- **Commands run as in the chat.** What one prints is the answer, one that says nothing is "Done.", and one the main window
  alone can do comes back with the reason.
- **"Needs your OK" is believed only while its turn runs** and the connection that said so lasts. After a reconnect the chat itself
  says what it waits on.
- **A letter typed with the cursor nowhere is the system's to write.** The field took the cursor and the letter was put in 25 ms
  later as text, so the second of two came first and an input method never saw it. Now the field has the cursor at once
  and the same key event goes round again, to it (`QuietKitOrder.keyAgain`). Handing the press on inside UIKit wasn't
  enough: letters arrived, a dead key and a space didn't.
- **The menus never use a closed window's actions.** Each item brings the window first. What a window that has just come back
  doesn't know yet (whether Hermes takes a new bot) dims an item and never drops what was chosen.
- **The real panel has tests of its own** (`QuietMacKitTests`, a macOS target). It is built clear, off the keys, on displays the test
  makes up. Above it a stand-in host with two Hermes drops connections, loses confirmations and renames chats' ids
  (`QuietPanelHost`): the sample chats couldn't, and hid most of what the review found.

## 27. Cards, email and answers in the menu bar's chat (2027-01-02)

§24 and §25 were built apart. Put together, everything a row in the menu bar's window did went to the main window's chat: a
tap did nothing with another chat open there, and an email's draft was asked for in that other chat.

- **A row acts for the chat it is drawn in.** In a panel a row knows its chat (`chatRowsKeptChat`), and its buttons go by that one:
  a card's answer, a quick reply, an approval, a question, an email. What is right only for the open chat takes no taps
  there, and what opens something brings the main window first.
- **An approval or a question is answered in the window** (`QuietPanelAnswers`), for the exact request that is drawn, once, and only
  while the chat still waits for it. Sending, done, failed and "answered elsewhere" show on the card. With the same chat
  open in the main window the answer goes through upstream's own code there, and both show what came of it: two
  ways to answer one request could each have sent it. A card takes no tap in its first 0.7 s, since a new one can come under
  a click meant for the last.
- **A password and a login are not asked for there.** A line says what the chat waits for, and "Open in Conduit" goes to it, at the
  card. Upstream's card for a secret is bound to the open chat, and a second way to send one isn't worth it.
- **An email card is whole there, Send too.** The draft is asked for in the panel's chat, in that chat's bot; "I sent the email" is
  said in that chat, once, and is held while the bot works, as in the main window. Each window has its own copy of a card, so
  Send never sends a version that window hasn't shown, and a change or a send in one is told to the other. The one
  outbox still lets a draft go once.
- **Quick Chat draws text alone**, so an email or a question there is a line and the way to the chat.
- **A file opened from that window** shows in the system's preview over it. It stood behind.
- **A launch that ended without Hermes stays where it ended.** With the bots never saved on the device nobody knew the main chat
  then, and the shell went there whenever they came, from under the person reading. On the iPhone and the Mac.
