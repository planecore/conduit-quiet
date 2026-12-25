# Conduit Quiet

A calm interface over [hermes-conduit](https://github.com/kaishi00/hermes-conduit). The services, the bridges and the
push code are upstream's own. Quiet is a new shell and new pages in `Conduit/Quiet/`, plus small marked edits, so
upstream can be merged in at any time. Hermes and its notifier plugin need no change.

| File | What it says |
| --- | --- |
| `PLAN.md` | What each part is built on, and what was decided on the way |
| `UPSTREAM_TOUCHES.md` | Every upstream file Quiet edits, and why |
| `HOST_CONTRACT.md` | What Quiet reads from the host, and what would be better with a change |
| `PERFORMANCE.md` | Measurements, Quiet against the full interface |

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

## Go back to the full interface

Settings > Advanced > Use full Conduit UI. The way back is in its Settings > Appearance. Quiet never writes
upstream's own appearance settings, so they are as you left them.

## Look at it without a host

Debug builds can open on sample chats:

    SIMCTL_CHILD_CONDUIT_UITEST=1 SIMCTL_CHILD_CONDUIT_HIDE_TIPS=1 \
      xcrun simctl launch booted com.matan.quiet -QUIET_UI_TEST_CHATS \
      -CONDUIT_UI_TEST_CONNECTED_DASHBOARD https://quiet-ui-test.invalid

More arguments choose what it shows:

| Argument | Shows |
| --- | --- |
| `-QUIET_UI_TEST_PLACE feed` | A page: `chat`, `feed`, `ideas`, `goals`, `library`, `connectors`, `space` |
| `-QUIET_UI_TEST_STEPS` | Folded steps, reviews, a work and its result, a second agent |
| `-QUIET_UI_TEST_WORKING`, `-QUIET_UI_TEST_QUESTION` | A reply under way; a question with choices |
| `-QUIET_UI_TEST_BROWSER`, `-QUIET_UI_TEST_BRIDGES` | The browser card; a host that serves every bridge |
| `-QUIET_UI_TEST_DRAWER 1` | Opens and closes the sidebar by itself and logs how late its frames were |
| `-QUIET_UI_TEST_PICTURE` | The agent with a see-through picture |
| `-QUIET_UI_TEST_EMPTY` | The pages before there is anything in them |
