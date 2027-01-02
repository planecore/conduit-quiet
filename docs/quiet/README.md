# Conduit Quiet

A calm interface over [hermes-conduit](https://github.com/kaishi00/hermes-conduit). The services, the bridges and the
push code are upstream's own. Quiet is a new shell and new pages in `Conduit/Quiet/`, plus small marked edits, so
upstream can be merged in at any time. Hermes and its notifier plugin need no change. Two optional plugins of Quiet's own
are in `host/`: one fits the bot's browser to the screen, one lets the bot draft email.

| File | What it says |
| --- | --- |
| `PLAN.md` | What each part is built on, and what was decided on the way |
| `UPSTREAM_TOUCHES.md` | Every upstream file Quiet edits, and why |
| `HOST_CONTRACT.md` | What Quiet reads from the host, and what would be better with a change |
| `PERFORMANCE.md` | Measurements, Quiet against the full interface |
| `TESTING.md` | What to test after a merge or a change, every bug fixed so far, and how to run it all |

## Build

    xcodegen generate --spec project.quiet.yml
    open Conduit.xcodeproj

Always `project.quiet.yml`: it takes upstream's `project.yml` whole and adds Quiet's identity and icon.

Before a build for a phone, fill in `Config/Quiet.xcconfig`:

- `QUIET_TEAM`: your Apple developer team id.
- `QUIET_RELAY_URL`: your own push relay. Apple delivers through upstream's relay only to upstream's app.
- `QUIET_LOCATION_PUSH`: `YES` once Apple has approved Location Push for the team. Signing fails before that.

Then build and install it:

    xcodebuild build -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      -project Conduit.xcodeproj -scheme Conduit -configuration Release \
      -destination 'platform=iOS,id=<UDID>' -derivedDataPath <folder>
    xcrun devicectl device install app --device <UDID> <folder>/Build/Products/Release-iphoneos/Conduit.app

The first build registers the bundle ids, App Groups and the phone with your team. It fails with "PLA Update available"
until you accept Apple's latest agreement at developer.apple.com/account. A clean Release build takes about 6 minutes on
an M3 Pro; use the same folder again and it's shorter.

## The Mac app

`ConduitMac` builds the same sources for the Mac, with Mac Catalyst in the Mac idiom. `Conduit/Quiet/Mac/` has its
window, menus, Settings and browser windows; `Config/Mac/` its Info.plists and sandboxes. `ConduitMacNotifications` and
`ConduitMacWidgets` build upstream's notification and widget extensions for the Mac. To look at it, with no signing:

    xcodebuild build -project Conduit.xcodeproj -scheme ConduitMac -configuration Debug \
      -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' -derivedDataPath <folder> \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
      QUIET_MAC_ENTITLEMENTS=Config/Mac/Entitlements/Unsigned
    CONDUIT_UITEST=1 CONDUIT_HIDE_TIPS=1 \
      "<folder>/Build/Products/Debug-maccatalyst/Conduit Quiet.app/Contents/MacOS/Conduit Quiet" -QUIET_UI_TEST_CHATS \
      -CONDUIT_UI_TEST_CONNECTED_DASHBOARD https://quiet-ui-test.invalid

A build signed that way can't use the Keychain, so it can't keep a sign-in. For real use, sign it with your team:
`-allowProvisioningUpdates -allowProvisioningDeviceRegistration` in place of the last two lines of settings, and
`-configuration Release`. That registers the Mac with the team.

### Quick Chat and the menu bar

- **Quick Chat**: ⌥⇧Space in any app. Type and press Return: it goes to the bot's main chat, and the answer comes over the
  field. Shift-Return is a new line; Esc, a click elsewhere or the keys again close it and keep the words. The bot's
  picture changes the bot (⌘1 to ⌘9), and so does its name by the camera; the choice after it is the main chat or a new
  one (⌘N). Files come by the clip, by paste or by drop; the camera takes a window or a display. ⌘O opens the chat in
  Conduit, ⌘. stops the reply. Commands work too. When the connection goes as a message does, it says "It may have gone" and
  looks for it in the chat once it is back, rather than offer the words again.
- **The menu bar**: a click on the icon opens the bot's main chat under it, and a click on the bot's picture there changes the
  bot. Drag an edge to resize it. A right click has the rest. The bubble is full for news, has dots while the bot works,
  and a mark when it waits for you: an approval, a question or an email is answered in that window, a password in the
  main one. macOS folds icons it has no room for behind a « of its own.
- **Settings > General**: the hot key, the icon, and opening at login.

What needs AppKit is in `QuietMacKit/`, a bundle the app loads as it starts.

A Mac has no Lock Screen cards, alarms, Apple Health, Focus or motion to share, no CarPlay or Watch, and no camera
scanner for a sign-in code. The app leaves those out. Notifications go through the same relay as the phone's.

## Notifications: your own relay

Apple delivers a push only from a relay that holds a key of the team that signed the app. The relay is upstream's, in
`relay/` of `kaishi00/hermes-conduit-notifier`, unchanged.

1. At developer.apple.com, Keys: make a key with Apple Push Notifications service, for Sandbox & Production. Its `.p8`
   file downloads once. It never goes in this repository.
2. On the server, in the notifier's `relay/deploy`:

       cp .env.example .env     # PUBLIC_URL, APNS_KEY_ID, APNS_TEAM_ID, APNS_TOPIC=<QUIET_BUNDLE_ID>
       mkdir -p data secrets    # the key goes to secrets/apns-production.p8
       sudo chown -R 1000:1000 data secrets
       docker network create pangolin

3. A build Xcode installed has a token of Apple's development server, and the relay sends to the production one unless
   told. Beside `compose.yaml`, in `compose.override.yaml`:

       services:
         conduit-push:
           environment:
             APNS_ORIGIN: https://api.sandbox.push.apple.com
           ports:
             - "127.0.0.1:9120:9120"

   Leave `APNS_ORIGIN` out for a build from TestFlight, with `QUIET_PUSH_ENVIRONMENT = production`.
   With the reverse proxy in Docker too, drop `ports` and put the relay on the proxy's network instead. The proxy then
   forwards to `http://conduit-push:9120`:

       networks:
         pangolin:
           name: <the proxy's network>
           external: true

   `TRUST_PROXY` is the number of proxies in front of the relay: 1 unless told, `"2"` for cloudflared and then nginx
   proxy manager.
4. `docker compose up -d --build`, with https in front of port 9120. The iPhone and Hermes both have to reach it, so
   no sign-in page goes in front. It needs Compose v2: the older `docker-compose` doesn't find `compose.yaml`.
5. In the app: Settings, Notifications, the relay's address, Save, then turn them on.

Pushes arrive this way on a physical iPhone Duo with a build Xcode installed. The TestFlight setting hasn't been tried.

## Email: the bot writes, you send

1. Put the plugin on the Hermes host. Copy this repository's `host/hermes-plugin-conduit-quiet-mail` there, and beside it:

       mkdir -p ~/.hermes/plugins
       cp -R hermes-plugin-conduit-quiet-mail ~/.hermes/plugins/
       hermes plugins enable hermes-plugin-conduit-quiet-mail
       hermes gateway restart

   Restart the dashboard as well (`hermes dashboard`, or its service): it takes new plugins' routes in only at its start.

   That is for the main bot. A bot with a profile of its own, `work` here, loads plugins from that profile alone, and the
   dashboard from Hermes' main folder alone. So it goes in both, and is turned on in both:

       mkdir -p ~/.hermes/plugins ~/.hermes/profiles/work/plugins
       cp -R hermes-plugin-conduit-quiet-mail ~/.hermes/plugins/
       cp -R hermes-plugin-conduit-quiet-mail ~/.hermes/profiles/work/plugins/
       hermes -p default plugins enable hermes-plugin-conduit-quiet-mail
       hermes -p work plugins enable hermes-plugin-conduit-quiet-mail
       hermes -p work gateway restart

   Then restart the dashboard. The main bot gets the tool too, from its gateway's next start. To update the plugin, replace
   every copy.

   Settings > Mail shows these lines for the bot that is open, and says whether the bot or the dashboard is missing it.
   Hermes installs in one line only from a git repository, and this folder has none yet. Once `planecore/hermes-plugin-conduit-quiet-mail` exists, set `mailIsPublished` to `true` in
   `Conduit/Quiet/Settings/QuietHostPlugin.swift`. Settings then offers to install it.
2. At account.apple.com, under Sign-In and Security, make an app-specific password for the app alone. It needs two-factor
   authentication. Don't reuse the one a mail client on the host has.
3. In the app: Settings > Mail. Enter your name, address and that password, and tap Check connection. It signs in and sends
   nothing. Each device needs this once: nothing of it is synced.
4. Ask the bot to draft an email, first to yourself.

Mail can go to any address at once, so read [what the host can and can't do](HOST_CONTRACT.md#email-drafts) before the
bot gets to read your mailbox as well.

## CarPlay

The car needs Apple's `com.apple.developer.carplay-voice-based-conversation` entitlement. Apple grants it to a paid team
on request, so `Config/Entitlements` leaves it out and the app doesn't show in a car. Once granted, add the key to the
app's file there.

## Bring in upstream's updates

    scripts/quiet-sync-upstream.sh --check   # what a merge would do; changes nothing
    scripts/quiet-sync-upstream.sh           # merge into this branch, generate, build

Run it on `quiet/main` with everything committed. It never pushes, and turns off pushing to `upstream`.

- **Merges cleanly:** it checks that no `QUIET` mark was lost, generates the project and builds.
- **Conflicts:** it stops with the merge open and lists the files. One that `UPSTREAM_TOUCHES.md` names is expected:
  take upstream's version and put the marked lines back. Any other file deserves a look first. Then `git add`,
  `git commit`, and run it again to build. `git merge --abort` puts everything back.

After a merge, run the tests:

    xcodebuild test -project Conduit.xcodeproj -scheme Conduit \
      -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:ConduitTests

Some fail without Quiet's doing: `TESTING.md` has their names. Then, from the same file:

1. Look up the files the merge changed (`git diff --name-only HEAD^1 HEAD`) under "What to test for which change".
2. Go through the smoke list, about 15 minutes, and the checks those files name.
3. A bug found and fixed gets its row under "Regressions" in the same commit.

## Go back to the full interface

Settings > Advanced > Use full Conduit UI. The way back is in its Settings > Appearance. Quiet never writes
upstream's own appearance settings, so they are as you left them.

## Look at it without a host

Debug builds can open on sample chats:

    SIMCTL_CHILD_CONDUIT_UITEST=1 SIMCTL_CHILD_CONDUIT_HIDE_TIPS=1 \
      xcrun simctl launch booted com.matan.quiet -QUIET_UI_TEST_CHATS \
      -CONDUIT_UI_TEST_CONNECTED_DASHBOARD https://quiet-ui-test.invalid

A second Mac app beside an installed one: build it with `QUIET_BUNDLE_ID=<another>`, and give it another hot key with
`-quiet.mac.quickChat.hotKey 80:15` (a key's number, then ⌃ 1, ⌥ 2, ⇧ 4 and ⌘ 8 added up).

More arguments choose what it shows:

| Argument | Shows |
| --- | --- |
| `-QUIET_UI_TEST_PLACE feed` | A page: `chat`, `feed`, `ideas`, `goals`, `library`, `connectors`, `space` |
| `-QUIET_UI_TEST_STEPS` | Folded steps, reviews, a work and its result |
| `-QUIET_UI_TEST_WORKING`, `-QUIET_UI_TEST_QUESTION` | A reply under way; a question with choices |
| `-QUIET_UI_TEST_CARDS` | A job's report with a file, a login and a question to type into, and an approval |
| `-QUIET_UI_TEST_FEED <file>` | The Feed's first run from a file, as an agent would answer it |
| `-QUIET_UI_TEST_BOARDS ask` | Cards: an order and a check-in; `compare`, or `answered` for their receipts. A path to a JSON file of cards, such as `ConduitTests/Fixtures/card-vectors.json`, shows those, with `-QUIET_UI_TEST_BOARDS_KIND stats` only that type. "Order it" fails, since it needs a host; the other buttons send |
| `-QUIET_UI_TEST_MAIL draft` | An email draft, and nothing that could send it. Also `reply`, `hebrew`, `long`, `people`, `odd`, `sent`, `declined`, `failed`, `uncertain`, `slow`, which takes nine seconds to send, `elsewhere`, sent from another device just now, `task`, begun in a side task, `foreign`, another chat's, and `nosetup`, without an account. `noplugin` and `nodashboard` are for the steps in Settings > Mail |
| `-QUIET_UI_TEST_WORKING -QUIET_UI_TEST_ENDS` | That reply, over after 25 seconds |
| `-QUIET_UI_TEST_BROWSER`, `-QUIET_UI_TEST_BRIDGES` | The browser card; a host that serves every bridge |
| `-QUIET_UI_TEST_DRAWER 1` | Opens and closes the sidebar by itself and logs how late its frames were |
| `-QUIET_UI_TEST_PAGES` | Two animated HTML pages in the main chat |
| `-QUIET_UI_TEST_JUMPS 1` | Opens a long chat, a short one and the long one again, and logs each time the messages moved |
| `-QUIET_UI_TEST_STREAM 1` | A long turn as Hermes sends one, that many times, logging each time the messages moved |
| `-QUIET_UI_TEST_SHORTCUT new` | Runs a shortcut, `new`, `voice` or `talk`; with `-QUIET_UI_TEST_SHORTCUT_AFTER 20`, that many seconds in |
| `-QUIET_UI_TEST_WALK` | The Mac app opening every page of the bot's panel in turn, logging each |
| `-QUIET_UI_TEST_NESTED` | A work's chat opens by itself over the main one |
| `-QUIET_UI_TEST_PANELS` | The Mac's sidebar and the bot's panel closing and opening by themselves |
| `-QUIET_UI_TEST_SCROLLED` | The Mac's chat scrolled up, with the way back to its end |
| `-QUIET_UI_TEST_PICK` | The Mac app opening a side chat, as a click does |
| `-QUIET_UI_TEST_WIDTH 1500` | The Mac's window that wide |
| `-QUIET_UI_TEST_SETTINGS general` | The Mac app with its Settings window open on that page |
| `-QUIET_UI_TEST_SETTINGS walk` | Switches Mac Settings pages, including Voice to General and leaving MCP servers. Look for `QUIET-SETTINGS done` |
| `-QUIET_UI_TEST_PANEL quick` | The Mac's Quick Chat, `quick`, or the menu bar's window, `menu`, two seconds in, or `-QUIET_UI_TEST_PANEL_AFTER` that many |
| `-QUIET_UI_TEST_PANEL_ASK "Hello"` | Sends that from Quick Chat; `-QUIET_UI_TEST_PANEL_BOT research` picks that bot first |
| `-QUIET_UI_TEST_ANSWERS` | Every message gets a reply, word by word. One with "allow" in it waits for an approval, one with "which" for an answer, one with "password" for that, and one with "lose" loses its connection as it goes ("lose it": before it arrived). `/status` prints a line |
| `-QUIET_UI_TEST_LAUNCH side` | A launch that brings a side chat back, with Hermes three seconds away; `saved`, `unsaved` and `nobots`, with Hermes out of reach for fifteen and the main chat's copy here, not here, and the bots never saved either |
| `-QUIET_UI_TEST_HEAVY` | With `-QUIET_UI_TEST_PAGES`: the same pages with far more to draw |
| `-QUIET_UI_TEST_PICTURE` | The bot with a see-through picture |
| `-QUIET_UI_TEST_EMPTY` | The pages before there is anything in them |
| `-QUIET_UI_TEST_REAL_SITE` | The Library with no Artifacts site, and the offer to install the plugin |
| `-QUIET_UI_TEST_NEWS` | A job's answer and Pulse's news, not opened yet |
| `-QUIET_UI_TEST_PUSHES` | Takes notifications from `simctl push`; Pulse's are from the chat `quiet-pulse` |
| `-QUIET_UI_TEST_ACTIVITY running` | A Live Activity, `running` or `finished` |
