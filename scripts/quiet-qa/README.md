# Testing tools

For testing Conduit Quiet by hand on simulators. What to test is in `docs/quiet/TESTING.md`.

    scripts/quiet-qa/qa.sh            # lists the commands

They need Xcode, XcodeGen and Python 3. Everything they build or record goes to `$QA_DIR`, or `quiet-qa` in the
temporary folder. Only XcodeGen writes here: the two projects, `driver/QuietDriver.xcodeproj` and
`live-activity/QuietLive.xcodeproj`, and the activity's plist, which git ignores. The app they drive is the one in `Config/Quiet.xcconfig`; `QA_APP` names another.

| File | What it is |
| --- | --- |
| `qa.sh` | The commands below |
| `driver/` | A UI test that never ends and does what `qa.sh do` tells it: taps, drags, typing, reading the screen, turning and folding. It works in an app that is signed in to a real Hermes |
| `frames.swift`, `motion.py` | Step through a recording: what changed in each frame, how far it moved, how often it turned back |
| `netcut.c` | Cuts or slows one app's network, and nothing else's |
| `live-activity/` | An app that does nothing but show a Live Activity, for the room beside the clock |

## Drive the app

    SIM=<simulator id>
    scripts/quiet-qa/qa.sh driver $SIM                          # in a shell of its own; ready after half a minute
    scripts/quiet-qa/qa.sh do $SIM "tapel Feed" "sleep 1" "el Ideas"
    scripts/quiet-qa/qa.sh do $SIM "tree"

**In a signed-in app everything is real.** `tapel` taps the first thing with that name: `tapel Delete` deletes, and
`tapel Allow` lets a bot do what it asked for. Look with `tree` or a picture first, and use a chat made for testing, or
the sample chats in `docs/quiet/README.md`, where nothing leaves the simulator.

Points are the app's, from its top left. Start the driver again after installing a new build. Opening the keyboard or
dismissing it is the same as on a phone, so turn the simulator's hardware keyboard off first.

## Cut the network

    scripts/quiet-qa/qa.sh launch $SIM                          # the app has to be started this way
    scripts/quiet-qa/qa.sh net $SIM off                         # on, off, or slow 800 (milliseconds)

It reaches the app's own sockets. A web view asks from a process of its own and stays online.

## Look at what moves

    export QA_DIR=${TMPDIR%/}/quiet-qa                          # or a folder of yours, for every command
    scripts/quiet-qa/qa.sh record $SIM 6 /tmp/switch.mov        # records, then sums up each move
    $QA_DIR/frames pull /tmp/switch.mov /tmp/f 40 60            # those frames as pictures
    scripts/quiet-qa/qa.sh viewport $SIM                        # a Debug build's own log of the chat's place

A recording has a frame only where something changed, so a long gap during a move is a hitch. One move with no turning
back is what a send, a chat switch and the keyboard should each give.

## Live Activities and the Watch

    scripts/quiet-qa/qa.sh live $SIM 2                          # 0 takes them away
    scripts/quiet-qa/qa.sh pair <phone> <watch>

Without `pair`, a simulated Watch never hears from its iPhone on iOS 27: the services for it aren't started. It takes a
minute or two and restarts the iPhone. Run it again after either one restarts, then install the Watch app and open both,
the iPhone's first.

## What was run

Each command was run once on 1 January 2027, on iPhone 18 Pro, iPhone Duo and Apple Watch simulators with iOS and watchOS
27.3. In the driver, `drag` with a hold was not.
