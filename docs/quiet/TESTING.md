# What to test, and how

For after a merge of upstream, and for a change of Quiet's own. It holds what four rounds of testing and fixing
(to 1 January 2027) went through on an iPhone, an iPhone Duo, a Mac and a Watch, and every bug they found.
Cards and email (SM16, SM17, CA, EM) came after them, and `QuietMailUITests` runs two of their checks on the screen.

1. [Smoke list](#smoke-list): about 15 minutes, after any merge or change.
2. [What to test for which change](#what-to-test-for-which-change)
3. [The full checklist](#the-full-checklist), by area.
4. [Regressions](#regressions): each bug fixed, and how to bring it back if it returns.
5. [How to run it](#how-to-run-it), and the failures that are known.
6. [What was never tested](#what-was-never-tested)

Ids are for good: a new check takes the next number, and a check that goes keeps its number unused. The ids of the
regressions are the ones the commits and `PLAN.md` §20 to §23 speak of.

**Before you start:** test in a bot and a chat made for it. A message costs money and a bot can act, so ask for harmless
things: "reply with only the word ok", a table of fruit, twenty lines of numbers, ten lines of Hebrew. Mute the Mac: a
simulator plays its sounds there. Approving, liking and declining, goals, "Run now" and the chat's text size all change
something on the host or on every device.

## Smoke list

On an iPhone simulator signed in to a Hermes, then the Mac. Run the unit tests first ([how](#the-tests)).

| Id | Do | Expect |
| --- | --- | --- |
| SM1 | Quit the app on a side chat, open it; again on a slow connection | One change: the launch screen, then the bot's main chat at its last message. On a slow connection "Opening conversation…" in between, for as long as it takes. Never the side chat first, never "What's on your mind?" on the way |
| SM2 | Send "reply with only the word ok" | The message goes to the top in one move, under the bot's name; the reply comes under it and nothing jumps as it ends |
| SM3 | Send a message of 14 lines, then one of 60 | The first is whole under the name. The second ends at about half the screen, with room for the reply under it |
| SM4 | Ask for a table of four columns and a Hebrew code block | No `\| a \| b \|` while it is written; words whole; the table fades at the edge it runs past; the Hebrew wraps, from the right, in one color |
| SM5 | Open the sidebar, open another bot, and tap Feed at once | Feed stays |
| SM6 | Scroll up in a long chat, open another chat, come back | The same line as when you left |
| SM7 | Open and close the keyboard at the end of a chat | The last message rides up and down with it. Behind the field the chat shows through, blurred and dimmed, with no solid band |
| SM8 | Open Ideas, Goals, the Library, a bot's page and every page of Settings | Each opens, and Back goes where it came from |
| SM9 | Cut the network, wait 10 s, bring it back | "Can't reach Hermes" and "Trying again every few seconds", the chat still readable; it reconnects by itself |
| SM10 | Ask for a turn of 30 s, go Home after 20 s | A Live Activity; it goes by itself once the turn is over and the app was opened |
| SM11 | Duo: cover, open upright, open sideways, with a chat and the keyboard | The bot's face is whole. On the cover the sidebar, New chat and call buttons are three round buttons apart, keyboard or not |
| SM12 | Mac: resize the window, ⌘1 to ⌘6, ⌘N, ⌘F, ⌘W and then Go > Feed | The page follows; after ⌘W the window comes back on Feed |
| SM13 | Mac: click a message and type; drop a picture on the chat | The letters are in the field; the picture is attached |
| SM14 | Mac: Bot > New Bot…, Esc, then ⌘Q | The sheet opens, and the app's process is gone in 2 s |
| SM15 | Watch: build it; with a pair, open a chat and send one message | The reply comes, with one tap on the wrist |
| SM16 | Ask the bot to compare three things on a card, and choose one | The sheet closes, one message of yours says which, and the card is one line that opens again |
| SM17 | Ask for an email to an address of your own, read the card, and tap Send | It arrives once, as it was on the card; the card says Sent and when, and the bot knows. Ask the bot to send one itself: it can't |
| SM18 | Mac: in another app press ⌥⇧Space, type, Return; Esc as it answers; ⌥⇧Space again | The panel is there at once and that app stays in front; the reply grows upward, over a field that stays still; it went on, and is in the bot's main chat |
| SM19 | Mac: click the menu bar's icon, type, pick another bot at the picture, pick the first again; Esc | That bot's main chat and its own empty field, then the first with the words still there; the main window's chat never changed; the app before is in front |

## What to test for which change

A merge changes what upstream changed: look up its files here. `UPSTREAM_TOUCHES.md` says what Quiet does in each.
Regressions are in *italics*.

| Changed | Run |
| --- | --- |
| `Views/RootView.swift`, `ConduitApp.swift`, `Services/InterfaceOrientationGate.swift`, `Info.plist` | SM1, LA1–LA6, DU1–DU9, MA1–MA5, *L4 L5 M1 M2 M5 M6 M7 M8 M9 M15 P16 V3* |
| `Views/ChatView.swift` | SM2–SM7, CO1–CO6, SE1–SE8, RE1–RE15, *all of "Sending and reading" and "Opening chats"*: *J6 F6 V10 L2 X5 Y1 Y5 Z6* are the ones another file's row doesn't name |
| `Services/TranscriptScroller.swift`, `Views/TranscriptView.swift`, `TranscriptModel.swift`, `TranscriptLayout.swift` | SM2, SM3, SM6, SM7, CO1–CO6, SE1–SE8, KB1–KB5, *F5 F6 T1 J1 J2 J4 J7 S3 S5 P11 P24 X4 R5 R6 R7 V1 V10 V12 M3 M14 Y2 Y5 Y6 Y8* |
| `Views/Components/MarkdownText.swift`, `SelectableText*.swift`, `MarkdownSelectionCoordinator.swift`, `MarkdownProseRun.swift` | SM4, RE1–RE8, MA8, *F9 J5 P19 P27 T2 M4* |
| `Views/ChatActivityRows.swift`, `ChatRowState.swift`, `CronReportCard.swift` | RE9–RE13, CA3, CA4, EM1, *F2 F3 F4 P10 P22 P23 O3 Y1 Y11* |
| `Views/Components/ComposerBar.swift`, `ComposerPasteTextView.swift`, `ReturnKeyTextView.swift`, `ComposerLayout.swift` | SM2, SM7, SM19, RE1, KB1–KB9, MA6–MA10, MA25, *F6 P18 P27 M1 M3 M13 O1 V1 Y2* |
| `Views/Components/ComposerVoiceMessageButton.swift`, `VoiceMessageBar.swift`, `Voice/*`, `V2VoiceButton.swift`, `LiveVoice*.swift`, `VoiceConversationSheet.swift`, `AppState+Voice*.swift` | VO1–VO7, DU1, DU2, *F7 V5 R10g R17d Y12* |
| `Views/OfflineChatBanner.swift`, `AppState+Connection.swift`, `AppState+BotMode.swift`, `DashboardTicketBridge.swift` | SM9, NE1–NE9, *O1 O2 O3 O4 O5 O6 O7 O8 L3 N2 V4 V6 X5 P9 Z4 Z8* |
| `AppState+Reconciliation.swift`, `ChatResumeCoordinator.swift`, `AppState+OpenChat.swift`, `AppState+Session*.swift`, `AppState.swift` | SM1, SM5, SM6, LA1–LA6, CO1–CO8, *C2 F1 L1 L2 L3 L4 S2 S3 S4 S5 N1 V2 V7 X4 Y9* |
| `AppState+SendMessage.swift`, `AppState+SlashCommands.swift`, `AppState+ResponseHaptics.swift`, `SentBubbleDrip.swift` | SM2, SM3, SE1–SE8, *F5 T1 J1 R5 R6 Y5 Y14* |
| `SessionContentSearch.swift` | PG8, *P3 P8 Y3* |
| `AppState+ScheduledJobs.swift`, `PushNotificationService.swift`, `AppState+AppIconBadge.swift`, `AppState+OneChatTwoDevices.swift` | PG1–PG5, LI4, *F2 F3 R10b R10c R17e R17f V9* |
| `LiveTurnActivities.swift`, `ConduitWidgets/`, `AppState+Widgets.swift`, `Shared/Widgets/` | SM10, LI1–LI5, *R10d R10e C1 Y13* |
| `Conduit/Watch/`, `ConduitWatch/`, `AppState+WatchCalls.swift`, `Shared/WatchVoice/` | SM15, WA1–WA17, *W2 W3 W4 W5 W6 W7 W8 W9 W12 W13 W14 W15 W16 W17 W18 W19 Y15 Z1 Z2 Z3 Z4 Z7 Z9* |
| `ImageGalleryViewer.swift`, `HTMLPreviewBlock.swift` | RE6, RE7, MA11, DU3, *M20 M21 P14* |
| `AuxiliaryViews.swift`, `WatchSettingsSection.swift`, `HandsFree…`, `Strings/*.xcstrings` | ST1–ST6, *M10 M22 P17 W14* |
| `Views/Login/`, `ConnectionSetupView.swift` | ST7, NE7 |
| `CarPlay/`, `Intents/`, `Phone/`, `HealthSettingsViews.swift` | Unit tests only: nothing here was tried by hand |
| `Conduit/Quiet/Shell/` | SM1, SM5, SM8, SM11, LA, CO, DU, PG8, *C2 C5 F1 F6 F7 F8 L4 M23 N1 V2 V7 V10 V12 S4 V11 P1 P3 P4 P5 P8 P15 R10f R11 R12 Y3 Y7 Z5 Z6 Z8* |
| `Conduit/Quiet/Chat/` | SM2–SM7, CO, SE, RE, *"Sending and reading" and "Opening chats"; J6 M11 P26 Y1 Y2 Y5 Y6 Y8 Y11 Y13* |
| `Conduit/Cards/`, `Conduit/Quiet/Cards/` | SM16, CA1–CA12 |
| `Conduit/Quiet/Mail/`, `host/hermes-plugin-conduit-quiet-mail/` | SM17, EM1–EM29, `QuietMailUITests`, the plugin's own tests |
| `Conduit/Quiet/Feed/`, `Ideas/`, `Goals/` | PG1–PG5, PG11, PG12, *F2 F3 O5 P2 P20 R8 R10b R10c R10f R17e R17f V9 Y10* |
| `Conduit/Quiet/Library/`, `Servers/` | PG6, PG7, *P16 P28 R9 R17a* |
| `Conduit/Quiet/Browser/` | PG9, *R16 R17b R17c* |
| `Conduit/Quiet/Settings/`, `Agent/` | PG10, ST1–ST6, *P17 P20 P27 R10a Y10* |
| `AppState+StreamEvents.swift`, `BackgroundChat*.swift`, `KeptComposerChat.swift`, `AppState+KeptChatSend.swift`, `ComposerDraftStore.swift` | SM18, SM19, MA19, MA20, MP1–MP5, *Q1 Q4 Q8 Q9* |
| `Conduit/Quiet/Mac/`, `QuietMacKit/`, `Config/Mac/` | SM12–SM14, SM18, SM19, all MA, *M1 M2 M3 M4 M5 M6 M7 M8 M9 M10 M11 M13 M14 M15 M20 M21 M22 P27 V1 V3 V5 V11 Y4 Y14 Q1 Q2 Q3 Q4 Q5 Q6 Q7 Q8 Q9 Q10 Q11*; for the panels MP1–MP9 |
| `Conduit/Quiet/Voice/` | VO1–VO7 |
| `Conduit/Quiet/Watch/`, `ConduitWatch/Quiet/` | SM15, WA1–WA17, *W2 W3 W4 W5 W6 W7 W8 W9 W12 W13 W14 W15 W16 W17 W18 W19 Y15 Z1 Z2 Z3 Z4 Z7 Z9* |
| `Conduit/Quiet/Widgets/` | LI1–LI5, *C1 R10d* |
| A new iOS, macOS or Xcode | Everything. First DU1–DU9, MA4, MA9, MA15 and LA5: they lean on how the system behaves |

## The full checklist

P is an iPhone, C a Duo's cover, D a Duo open, M a Mac, W a Watch.

### Launching

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| LA1 | P C D M | Quit on the main chat, open | The main chat at its end, in one change |
| LA2 | P C D M | Quit on a side chat, open | The main chat. The side chat is never drawn |
| LA3 | P | Cut the network, then open | The main chat's saved copy, then "Can't reach Hermes"; one change, no empty chat |
| LA4 | P M | With the app quit, open a `conduit://` link to a side chat | That chat, and it stays |
| LA5 | P C D | Open with the device held sideways | P: upright from the first frame. C and D: no spin. Look at the recording's frames |
| LA6 | P | Leave the app for a minute, and for ten; come back | The same chat at the same place, and what is new under it |

### Opening chats

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| CO1 | P C D M | Open five chats one after the other, short and long | The chat comes once, at its end. No second jump, and the title changes with it |
| CO2 | P D M | Go back and forth between two chats, quickly | The last one tapped is the one shown, with its own draft in the field |
| CO3 | P D M | Scroll up, open another, come back | The same line |
| CO4 | P | Open a chat that had a message since it was last seen | The saved copy, then one move to the new message |
| CO5 | P D M | Switch bot, then tap Feed, Ideas or Goals within two seconds | The page stays; the chat is there when you go back to it |
| CO6 | P | Open a chat of some hundred messages and flick up six times | No stutter; no row changes its height in sight |
| CO7 | P M | New chat; New chat with another bot; each again with the network slow | The chat left isn't shown again, and what is typed goes to the new one |
| CO8 | P M | Open a chat from search, from a work's row and by Back | The right chat, and Back returns |

### Sending and replies

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| SE1 | P C D M | Send one line, 5, 14, 60 and 100 lines | SM2 and SM3: one move, 0.5 to 0.6 s, no turning back |
| SE2 | P M | Send from far up in the chat | Lands as in SE1 |
| SE3 | P M | Send two messages close together | Both there, in order, once each |
| SE4 | P M | Watch 60 lines being written, at the end and scrolled up | At the end: the message stays, the reply grows under it. Scrolled up: nothing moves |
| SE5 | P M | Stop a reply | It stops, keeps its width, and the field is free |
| SE6 | P M | Send a picture, three pictures, a PDF and a text file; take one off before sending | Each shows in the field and in the message; the bot read it |
| SE7 | P M | Edit a sent message, then cancel; edit and send | Nothing changes until it is sent |
| SE8 | P M | Send while a reply is being written | It steers, or waits, and says which |

### Reading

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| RE1 | P C D M | Scroll text, pictures and code under the header and the field, light and dark | The chat goes on behind both, blurred and dimmed by the system's soft edge. The name, the field's words and the buttons stay readable over it, and there is no solid band |
| RE2 | P D M | A reply in Hebrew, one in both, a list in Hebrew | Each line from its own side; nothing cut at the edge |
| RE3 | P D M | Code: Swift, Hebrew without a language, one line of 200 characters | Colors for Swift alone; the Hebrew wraps; the long line scrolls and shows that it does |
| RE4 | P D M | Tables: two columns, five, long words | Words whole, a fade where it runs on, Copy past the corner on a Mac |
| RE5 | P | Long-press a message of one line, and one of 60 | The menu, with the message's first lines at full size |
| RE6 | P M | Open a picture, zoom, close; one the host no longer has | It opens; "Image unavailable" asks again on a tap |
| RE7 | P M | Open a link, a link's card, an HTML page | In the app's browser; Back comes back |
| RE8 | P D | Select words, and tap a row with the keyboard up | The selection holds; the tap puts the keyboard away and selects nothing |
| RE9 | P M | A turn of several tools, while it runs, when it ends, and opened | "Working for", then "Worked for" with the time of the work alone |
| RE10 | P M | A chat a scheduled job reports into | One line that names the job and opens the run. Never `{"items":` |
| RE11 | P M | A chat where a handed-out task came back | One card. Nothing that is written for the bot |
| RE12 | P M | Scroll up a little, with the last reply in sight, then further | The jump button only once something is out of sight |
| RE13 | P M | A job whose report delivers a file and goes on after it | One report card with the file and the last words in it. No bubble of the person's |
| RE14 | P D | An approval: scroll Allow under the tabs, between them and the field, and under the bot's name, and press there | Nothing is allowed. Where Allow is clear of the bars it works |
| RE15 | P D M | The first message of a new chat, recorded | It fades in at once. No blank page first |

### Cards

`-QUIET_UI_TEST_BOARDS` in `README.md` shows them without a host.

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| CA1 | P C D M | Each type in `card-vectors.json`, light and dark | One surface, the chat's corners and margins, nothing cut at the side. Maps and pictures keep their own shape |
| CA2 | P D M | Tap a card's button; tap it twice | It waits in the button; one message, once. The others can't be tapped meanwhile |
| CA3 | P M | Answer a card that asks; quit and open; look on another device | One line with a check and the answer, and the same on each |
| CA4 | P M | Open that line and tap the other button | Your second message, and the line names the new answer |
| CA5 | P | Tap a button of a card that Hermes acts on, out of reach | "That didn't reach your Hermes. Tap again to retry.", and the button is there to be tapped |
| CA6 | P C D M | A comparison of three: open each, choose one | Every fact in the sheet; Choose always in reach; "Nothing is bought or booked" |
| CA7 | P M | A question of Hermes' with a recommended choice; Something else… | The tag and not "(Recommended)" in the words; a field, and what was typed is the answer |
| CA8 | P M | An approval: read the command, Allow once; open the line after | The whole command, in both. Don't allow beside it |
| CA9 | P | The same at the largest text size, in Hebrew, and with VoiceOver | Buttons stack and nothing is cut; a Hebrew card from the right, its table too; each button says its name and whether it was sent |
| CA10 | P M | Leave a card with Yes and No, talk of something else, then say "Yes" to another question | The card stays a card |
| CA11 | P M | Ask for two cards with the same Yes and No, one after the other. Tap Yes on the first; quit and open; look on another device | Only the first folds, after the relaunch too. On the other device both stay open |
| CA12 | P M | Tap Yes and No of one card as close together as you can; Choose twice | One message |

### Email

`-QUIET_UI_TEST_MAIL` in `README.md` shows the card without a host or a server, and sends nothing. Use an address of your
own for the rest.

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| EM1 | P C D M | Ask for a draft; ask for a change to it | One card, at the newest place, with From, everyone in To, Cc and Bcc, the subject, the text and each file with its size |
| EM2 | P M | Set up Mail with a wrong password, then the right one; Check connection | "wrong" in plain words, with the way to Apple's page; then that it works. Nothing is sent |
| EM3 | P M | Edit, change a word and someone in Cc, Save, Send | What arrives is the edited one, and the bot is told of your changes |
| EM4 | P | Tap Send twice, fast; Send on two devices | One email. The other device says "It's being sent from another of your devices.", then that it was sent |
| EM5 | P | Ask the bot for a change while the card is on the screen | The card says it was changed, and has no Send until the new version was shown |
| EM6 | P | Send out of reach of the network | "offline" in words, and Send is there again. Nothing goes later by itself |
| EM7 | P | Kill the app during Send | "nothing was sent" or "may have been sent", and never a second email |
| EM8 | P M | Don't send | One line; the bot hears it; opening the line lets you send after all |
| EM9 | P | A draft of 60 lines | "Show all" stands where Send would, until it was opened |
| EM10 | P M | Hebrew and English in the subject, the name, the text and a file's name | Right on the card, in Apple's Mail and in one other mail app |
| EM11 | P M | A reply to an email the bot read with Himalaya; one to all | It joins that conversation in Mail; the card shows what it answers, with the quote folded |
| EM12 | P | A name that looks like another address; an address with a Cyrillic letter; a reply to a stranger | Each has its own line under the person |
| EM13 | P M | After a send, look in Sent | It is there once, with Bcc in it. The one who gets it can't see Bcc |
| EM14 | P W | A notification of a turn with a draft; the same chat on the Watch; a call | No Send anywhere but on the card |
| EM15 | P M | Tap Send and open another chat at once; then quit the app before going back | Nothing in the other chat. Back in the first one, the bot hears it, once |
| EM16 | P | A PDF of some MB in a draft; then a draft with two files, one removed in Edit | Each has its kind, size and Open. Send is there once the files are, with no "Try again" |
| EM17 | P M | Lose the network at the very end of a send, find the email in Sent, tap It did arrive | One line that says Sent, the bot hears it, and no device offers Send |
| EM18 | P M | A draft to 12 people; double-click Show all | "and 8 more", and Show all where Send would be. The second click doesn't send |
| EM19 | P M | Open the app from a notification while the phone is locked, then unlock; sign out of Hermes and in again | Never "Set up Mail" once it is set up |
| EM20 | P M | Send a draft with some MB over a very slow line (more than ten minutes), and look at it on the other device | There it is being sent the whole time, with no Send |
| EM21 | P M | Tap Send on the iPhone, lock it at once with the network off, wait 11 minutes, send from the Mac, then unlock the iPhone with the network on | One email. The iPhone says the draft changed or was sent elsewhere |
| EM22 | P M | Ask the bot in another chat for a draft by its id; compact the draft's own chat and ask there | "another chat's", with nothing of the draft; in its own chat it is there and can be sent |
| EM23 | P M | Settings > Mail for a bot with its own profile: without the plugin, with it only in the profile, with it in both | The lines for both; those for the dashboard; no lines |
| EM24 | P | Ask for a draft with a file from the bot's working folder and one from Downloads, then one with `~/.ssh/config`, one with a file in `/tmp`, one with a file that lies loose in the home folder | The first two are on the card. For the others the bot says where a draft takes files from |
| EM25 | P | Send the bot a photo in the chat and ask for a draft with it; again with its terminal in a sandbox | The photo is on the card both times |
| EM26 | P M | Open a chat with a draft that was sent more than a week ago, and one that was sent yesterday | For the first, "Sent" and the day on the device that sent it, and "no longer on your Hermes" on the others. The second still shows its text |
| EM27 | P M | Ask for a draft with an emoji that has a skin tone, a flag, Hebrew with niqqud; then for one with a zero-width space in a word | All of the first is as written, and nothing is said of it. The second says how many characters were taken out |
| EM28 | P M | A reply to an email; tap what it answers | Their words, and under them the one id that goes along. Nothing else of theirs is in what arrives |
| EM29 | P M | Settings > Mail on a Hermes without the plugin | Before the tap it says what is installed, from where, and that it runs with Hermes' rights. The line under it has `--ref` and a commit of 40 characters |

### Keyboard and field

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| KB1 | P C D | Open and close the keyboard at the end, and scrolled up | The chat rides with it, in about 0.4 s, and lands where it was |
| KB2 | P C D | Type ten lines | The field grows to its cap, then scrolls with its lines fading at the edge |
| KB3 | D | Turn and fold with the keyboard up | The chat, the keyboard and the last reply are all there |
| KB4 | P C D | Tap the chat with the keyboard up, on words and beside them | It closes |
| KB5 | P | Switch chats and pages with the keyboard up | It closes, and nothing is left behind it |
| KB6 | P M | Hebrew, both directions, emoji | The cursor and the line's side follow |
| KB7 | P | Discuss on a Feed card | The words are in the field with the cursor after them. Clear them: nothing is sent |
| KB8 | M | Paste text of 5 KB, and a picture | The text as an attachment, the picture with its name |
| KB9 | P D | In a question's field, and a login's, in the chat: tap, type, tap again in the middle of the words, hold | The keyboard stays and the cursor moves. A tap on the card's words closes it |

### Without a network

`qa.sh launch` and `qa.sh net`, for a simulator alone.

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| NE1 | P C D | Cut it with a chat open | The banner within 8 s, on a ground of its own; the chat can be read |
| NE2 | P | Retry while it is cut | Nothing changes: not the banner, not the field |
| NE3 | P | Open another chat while it is cut | Its saved copy under its own name, within a second |
| NE4 | P | Open Feed, Ideas and Goals while it is cut | What was kept, or a line that says why it is empty |
| NE5 | P | Cut it during a turn | "Working for…" goes on. After the network is back, the reply |
| NE6 | P | Bring it back after 10 s, and after 5 min | It reconnects by itself: tries come 5 s apart, then further apart, up to 5 min |
| NE7 | P | Out of reach; then with a sign-in Hermes refuses | Retry alone; then Sign In too |
| NE8 | P | New chat while it is cut | The chat you were in stays |
| NE9 | P | Cut it, and launch: with the main chat saved, and with only a side chat saved | The saved main chat; the side chat, and "Your main chat isn't saved here." in the banner |

### Pages

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| PG1 | P C D M | Feed: scroll to its end, open a card | No card says its heading twice; the run opens as the list it is |
| PG2 | P C D M | Ideas: open one | Its page, with Back |
| PG3 | P C D M | Goals: with some, without any, while loading | Rows clear of the tab bar; a line when there are none |
| PG4 | P D | On a test server: like one, decline one, and switch server | Each kept where it was made |
| PG5 | P M | Open what a job or Pulse said, from the page and from a notification | The same page, and its dot goes |
| PG9 | P C D M | With no Pulse: a notification of the Feed's job and one of the Ideas' job, then open each page | Each page has its own dot, and opening it takes it away for good |
| PG6 | P C D M | Library: open an app, go back; pin it and open it from the sidebar | No tab bar under it on P and C; its own icon once opened |
| PG7 | P M | Connectors | The servers of the bot chosen |
| PG8 | P C M | Search a word you said, one only a tool returned, and one that was both said and returned | The first and the last show the words around them. A chat where only a tool had it is there by its title alone. One tap closes the page |
| PG9 | P M | A bot with a browser at work: watch, touch, type, fold | The page follows; the keyboard comes only when asked for |
| PG10 | P C D M | The bot's page from its face: model, effort, answers, memory | The whole face is the button; jobs by name, in words |
| PG11 | P C D M | Feed after the next morning's run (or Generate): scroll past each kind of card, over a chart and along a row of places; tap an option, a link and the page button; Discuss one | Items show more than they say. Scrolling over a chart scrolls. Nothing in a card asks for an answer. Discuss has the card's facts in the field |

| PG12 | P M | On the host, add a line to the Feed job's prompt; open the Feed. Then change one of the app's own sentences there; open it again | The line is still there, with the app's newest words around it. The second time nothing changes, and the prompt's sheet offers the app's |

### Settings

| Id | On | Do | Expect |
| --- | --- | --- | --- |
| ST1 | P C D M | Open every page, to its end | Back comes back to Quiet's list, from Voice too |
| ST2 | M | Read each page for "iPhone", in English and one other language | Only where an iPhone is meant |
| ST3 | P | The largest text size | Sidebar names whole, nothing over anything; the chat's message stops clear of the name |
| ST4 | P M | Light and dark | Everything readable; on a Mac, a pinned white icon has an edge |
| ST5 | P | Turn Quiet off and on | Each interface is as it was left |
| ST6 | P | VoiceOver over the chat and a page | Every button has a name; the host's status isn't read |
| ST7 | P | On a clean simulator: sign in, sign out | Continue works with the keyboard up |

### iPhone Duo

| Id | Do | Expect |
| --- | --- | --- |
| DU1 | Cover, keyboard down and up, no Live Activity; then a Live Activity with the keyboard down; light and dark | Sidebar, call and New chat as three round buttons, each in its own glass |
| DU2 | Cover, keyboard up, one and two Live Activities | Two buttons: the sidebar's with its dot, and "…" with Call and New chat; each works. No jump as the keyboard comes. Close it, or end the activity and open the chat again: three buttons. Also let one begin and end with the keyboard up: never over the clock |
| DU3 | Cover: hold it sideways and back, six times | It turns each time. It stopped once, see *L5* |
| DU4 | Open upright, one and two Live Activities, in a main and a side chat | The face moves aside, whole; the buttons are whole |
| DU5 | Open sideways: three columns | Sidebar, chat and the bot's page; its rows clear of Settings and Search |
| DU6 | Fold and open in a chat, mid-scroll, with the sidebar open, during a turn | The same chat at the same place; the turn goes on |
| DU7 | Fold and open with a sheet up | The sheet is there |
| DU8 | Open a video, a picture and a Library page, and hold it sideways | They turn; the chat comes back as it was |
| DU9 | Cover: DU2 with something unread in another bot, and after it | The sidebar button's dot, also once the button is back out of the menu, and no dot where the button isn't |

### Mac

| Id | Do | Expect |
| --- | --- | --- |
| MA1 | Resize from the smallest to the screen's size, and with the sidebar closed | 880×520 and up; one width of text |
| MA2 | ⌘W, then each item of the Go, File > New Chat With and Bot menus, and a click on the Dock | The window comes back, where the item says; New Bot's sheet and the bot's panel are up in it. Go > Back brings the window alone |
| MA3 | Every menu, item by item | No tabs, no AutoFill, no dead Help; the app is called Conduit Quiet; Quit ends the process |
| MA4 | Open it six times | The last message, no jump button. A strip with the title in the middle shows for 0.2 to 0.5 s: known, not fixed |
| MA5 | Full screen and back, ⌘M, ⌘H, ⌃⌘S, ⌥⌘I | As on any Mac |
| MA6 | Click in the chat at six places and type: a word as fast as you can, one in Hebrew, ⌥E and then E, a space and a letter; one with a Japanese or Chinese input method | All of it is in the field, in order; "é"; the input method's list comes up at the first key |
| MA7 | With New Bot up, or the cursor in Search, type | Nothing goes into the field |
| MA8 | Select over several blocks, ⌘C | The clipboard holds all of them |
| MA9 | Drop a picture, a PDF and a text file on the words, the empty room, a table, the field, the header, the sidebar | Attached each time, by name. Not on the title bar |
| MA10 | Return, Shift-Return and Option-Return; ⌘Z | Sends, a new line, a new line; undone |
| MA11 | Open a picture; Library > an app > Go > Back | The picture under the bar; the Library |
| MA12 | Click two chats and then ⌘3, 50 ms apart | The page stays |
| MA13 | Right-click a message; a second time after Esc | The menu. A Siri chip beside it is the system's |
| MA14 | ⌘, and All settings; scroll it a little at a time | Its title is its own, and the rows fade under it, never through it |
| MA15 | Drag a pinned app to another place in the sidebar; drag something inside a Library app; drop a file on an app's own place for files | The pinned app stays where it was put; the page gets its own drag and its own file, and the chat attaches neither |
| MA16 | Send a file that takes some seconds to go up, and ⌘Q at once | The window goes at once, the process once the file is up, and after half a minute at most |
| MA17 | Quick Chat over a full-screen app, on a second display and on another Space | On the display with the pointer, at its bottom center; the Space doesn't change |
| MA18 | In Quick Chat: a paperclip's file, a picture pasted, a file dropped, the camera's picture; Esc and open again | Each is attached by name and still there, with the words. No permission is asked for |
| MA19 | In Quick Chat: pick a bot at the picture, then Main chat, Side chat and New chat under the field | The name and the choice say where Return sends, and it went there. The next time it is opened, after ten minutes, it is on Main chat |
| MA20 | A turn from Quick Chat that asks for an approval | It says so, and the button leads to that chat |
| MA21 | Settings > General: record another hot key, one another app has, and turn it off | It works at once; the clash is said; nothing listens |
| MA22 | The menu bar's window with the main window closed; then a click on the Dock | It works alone; the main window comes back, and the app was in the Dock all along |
| MA23 | Resize the menu bar's window, close and open it, quit and open the app | The size it was left at |
| MA24 | Right-click the icon, item by item | Each does what it says; Quit ends the process, icon and all |
| MA25 | Drop a picture on the words of the menu bar's window while the main window is open | Attached there, not in the main window |
| MA26 | Remove the bot picked in a panel, or make its chat fail | The main bot, and a line that says why |
| MA27 | Move `QuietMacKit.bundle` out of the app's `PlugIns` and open it | The app as it was before the panels, and Settings leaves both out |
| MA28 | In the menu bar's window, with another chat open in the main one and then with the same: allow, refuse, pick an answer, type one | Once each, in that chat; sending and then what became of it on the card; the main window's other chat is as it was |
| MA29 | The same with a password asked for | A line and "Open in Conduit", which leads to the card |
| MA30 | A card's buttons and a suggested reply in that window | The answer is in its chat, and the card folds |
| MA31 | An email card in that window: Edit, Open on a file, Send; look at the same card in the main window | The editor and the file are over the window and it stays; one email; the other card says it was changed, then sent |

**The Mac's panels on a real host.** The sample chats can't show these, and the tests stand on a made-up Hermes. Do them on
bots and chats made for it.

| Id | Do | Expect |
| --- | --- | --- |
| MP1 | Type in Quick Chat, don't press Return. Switch to another Hermes in the main window, then delete the bot on the first | The field is the other bot's at once, and a line says where the words wait. They are there when you go back |
| MP2 | Ask for a long reply, and send "ok" in the middle of it, with Queue and then with Steer as the busy choice | Queued: nothing of the running reply under "ok", then its own answer. Steered: what is said from there on |
| MP3 | Press Return and turn Wi-Fi off at once; look at the chat on the phone; turn it on. Again in New chat | "It may have gone. Check the chat.", then the answer, or the words back with a line that says so. One message and one side chat on the phone |
| MP4 | A turn that asks for an approval; put the Mac to sleep; approve on the phone; wake it | "Needs your OK" goes by itself, in the panel and on the icon |
| MP5 | The same chat in the main window and under the icon: let it stream, stop it, type in both, change the bot in the main window | The same rows in both; each field keeps its own words, and the icon's stay with its bot |
| MP6 | `/new` in Quick Chat, and then a question | The question goes to the new chat, and its answer shows |
| MP7 | The installed app's own ⌥⇧Space over a full-screen app and on a second display, Esc, and with Hebrew and an input method on | The panel is there ready to type, and the app before has the keys after |
| MP8 | Drop a large file, and a picture from Photos, and press Return at once | "Still reading the file", and then it goes with the file |
| MP9 | A signed Release opened at login, no window open, left for an hour, then sleep and wake; ⌘Q | The icon tells news all along; the process is gone after Quit |
| MP10 | An approval under the icon: tap Allow as you allow it on the phone; pick another bot right after the tap | One of them counts, and the card says so; nothing reaches the other bot |
| MP11 | An email to yourself, sent from the icon's window with another bot's chat open in the main one | It comes once; the bot of the window hears it, in its chat |

### Apple Watch

| Id | Do | Expect |
| --- | --- | --- |
| WA1 | First open, with the iPhone's app never set up | "Open Conduit on iPhone" |
| WA2 | The faces, 40 mm and 49 mm, smallest and largest text | Names on two lines, buttons of 40 pt, nothing over anything |
| WA3 | Open a chat, scroll it with the Crown | At the last words, clear of the buttons |
| WA4 | Send one message, and two in a row | Each once; the second waits for the first |
| WA5 | Wait for a reply with a tool before it | One tap on the wrist, with the reply itself |
| WA6 | A reply of more than 1,600 characters | It is cut, and says that the rest is on the iPhone |
| WA7 | Turn the iPhone off and open the chat | The chat's last words at once, then "Waiting for your iPhone…", then "Can't reach your iPhone." |
| WA8 | Sign out on the iPhone and send | The words stay, and it says why they didn't go |
| WA9 | Kill the iPhone's app during a send, retry | The message is there once |
| WA10 | A call: start it, hang up | The faces, on the bot that was called |
| WA11 | Each complication, each shape | It opens what it names |
| WA12 | Leave the chat open for 30 min | It goes on following; nothing flickers |
| WA13 | With a bot open on the iPhone that isn't the main one, restart the Watch and tap the voice message complication at once | It records from the first moment; the main bot's name comes over it; the message is in that bot's chat |
| WA14 | Send a message on the Watch and take the iPhone out of reach as it goes | "It may have gone", or "Not sent" where the iPhone can't have it. Once it is back, the chat says which; the same words said again are there once |
| WA15 | Sign out on the iPhone with the Watch's app shut, then open the chat on the Watch | No words of the account that left, and no faces |
| WA16 | Record a message on the Watch, and close Conduit on the iPhone from its app switcher as it goes out | Its words show on the Watch with "It may have gone", and go once the chat has it. Never "Not sent" beside a message that is there |
| WA17 | With the Watch's app a build behind the iPhone's: sign out on the iPhone; then tap the voice message complication with another bot open on the iPhone | The chats go from the Watch; the message goes to the main bot |

### Live Activities, notifications and widgets

| Id | Do | Expect |
| --- | --- | --- |
| LI1 | A turn of three tools or 20 s, then Home | The card comes |
| LI2 | After LI1, open the app for 2 to 3 s and leave again | The card comes back, and goes within about 20 s of the turn's end |
| LI3 | See the turn end in the app | No card is left |
| LI4 | Tap a notification of a chat, of a job and of Pulse, with the app open and quit | Each opens its own, and its dot goes |
| LI6 | A reply in another bot's main chat; open that bot, and go back within a second | Its dot is gone, and doesn't come back |
| LI7 | A job that reports into a bot's main chat, in Hebrew too: read it there (`-QUIET_UI_TEST_REPORTS` shows one) | The report is on its own side, under the job's name in words; "1 new answer", the dot and the number on the icon go |
| LI5 | Each widget and control, and after a change of server | The server's own data |

### Voice

Needs a microphone, so a device. VO5 and VO6 can be looked at on a simulator with `-QUIET_UI_TEST_SHORTCUT voice`, which
records silence.

| Id | Do | Expect |
| --- | --- | --- |
| VO1 | Hold the mic and speak; slide up to lock; slide away | Sends once; locks; sends nothing |
| VO2 | Tap the mic | It writes what you say |
| VO3 | Tap the call button, and twice quickly | One call, its screen up at once |
| VO4 | Hang up before it connects, and during it | The chat, and what was said in it |
| VO5 | The voice widget's link while another chat is opening | It records in the chat it shows, or not at all |
| VO6 | Begin a voice message from the Lock Screen, Control Center, the Action button or a complication. Tap Send; do it again with Stop, then Send. On P, C and D, at the usual and the largest text size | Send beside Stop: one tap ends the recording and sends it, once. Stop keeps it to hear first. Out of reach, it stays with its Send and says why |
| VO7 | On P, C and D: tap the field, hold the mic, slide up to lock, Cancel; then hold and let go. With a draft of six lines in the field too | The keyboard stays the whole time and nothing moves; the mic is on one line with the trash and the time; the draft is there again, its lines fading at the field's edges |

## Regressions

One row for each bug that was fixed. **Seen** says how the fix was checked: *app* in the running app, *test* by a unit
test alone, *read* only read and built. Where a test is named, it guards the rule; "by hand" means nothing does.

### Opening chats and launching

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| F1 | Switch bot, then open Feed within 2 s. It failed every time | Feed stays | `QuietPlaceGuard`, `QuietShellDuties` | `QuietPlaceGuardTests` | app P M |
| V11 | Mac: Feed, ⌘W, open the window again, click the chat, type | The letters arrive: a page belongs to its window | `QuietPlaceGuard` | `QuietPlacesTests` | app M |
| S2 | Open a chat over a slow network (`net slow 800`) | Title and messages change together | `QuietComingChat`, `QuietShellModel` | `QuietComingChatTests` in part | read |
| S3 | Scroll up, open another chat, come back | The same line, not the end | `QuietReadingPlaces`, `TranscriptScroller` | `QuietChatOpenTests` | app P M |
| S4 | Tap a chat, then another thing within 200 ms | The chat doesn't open over it | `QuietChatTrail` | by hand | read |
| S5, J4 | Open a chat seen before that has a new message | Hidden until its rows stand still (about 90 ms), then one move | `QuietChatSettle` | `QuietChatOpenTests`, `QuietFreshRowsTests` | app P |
| L1, L2 | Quit on a side chat, open. Also with the network cut | The main chat alone, one change | `QuietReadingPlaces`, `ChatResumeCoordinator`, `QuietShellDuties` | `QuietLaunchChatTests` | app P |
| X4 | Scroll up, quit, open | The newest message | `AppState+Reconciliation` | `QuietLaunchChatTests` | app P M |
| L3 | Open a chat that was never kept, with the network slow | It loads. Not "No saved copy", not "What's on your mind?" | `ChatView` | by hand | read |
| L4 | Quit, then open a `conduit://` link or a notification | Its chat stays | `QuietPlaceGuard`, `AppState+Quiet` | `QuietPlaceGuardTests` in part | read |
| L5 | iPhone: open held sideways. Duo's cover: turn it after opening | No spin; the cover turns. `Info.plist` lists portrait alone, and a cover obeys the list, so `QuietDuoTurning` lets it turn | `QuietDuoTurning`, `InterfaceOrientationGate`, `Info.plist` | `InterfaceOrientationTests` for the list | app P C D |
| N1, V2, V7 | New chat with `net slow 800`, and with the network cut; type within half a second | The old chat doesn't come back before the new one; if none starts, it is back at once; the keyboard comes once | `QuietComingChat` | `QuietComingChatTests` | app P, cut; slow not run |
| M5 | Mac: click between chats | As S2 | `QuietMacRootView` | as S2 | read |
| M23, C5 | Switch to another bot with a long chat | The menu slides shut before the work: one stall of about 0.4 s under the cover, not three | `QuietRootView` | by hand, Instruments | app D |
| C2 | The sidebar with 250 chats | `quietSidebarContent` stays near 1% of the main thread | `AppState+Quiet` | `QuietListKindsTests` | app D |

### Sending and reading

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| F5, T1 | Send 12 to 14 lines | Whole, clear of the name | `TranscriptScroller` (`replyHoldOffset`) | `QuietSentMessageStopTests`, `QuietSentMessageHeadTests` | app P |
| J1 | Send anything, record it | One move | `QuietSendLanding`, `TranscriptScroller` | `TranscriptScrollerTests` | app P |
| J2 | Open the keyboard at the end | The chat rides with it over 0.39 s | `TranscriptScroller` (`quietKeepEndOverBar`) | by hand | app P |
| J5 | Ask for a table and watch it being written | No bars and dashes before it is a table | `QuietStreamedTable` in `QuietCodeLook` | `QuietStreamedTableTests` | app before, test after |
| J6 | Let a long reply end; stop another | Its bubble keeps its width | `QuietBubbles` | by hand | read |
| J7 | Duo open sideways, keyboard up, turn it upright | The last reply stands over the field | `TranscriptScroller` | by hand | app D |
| F6, V10 | RE1 and RE14. A solid band that hid the chat was the first answer to text under the face and the field, and the owner took it back: don't bring it again | RE1 and RE14 | `ChatView` (the system's soft edge), `QuietRowTap`, `TranscriptView` (`hitTest`) | `QuietRowTapTests` for the press | app P C D M |
| V12 | The largest text size, send 14 lines | Clear of the name's second line | `QuietHeaderRoom` (`clearance`) | `QuietAfterReviewSmallRulesTests` | test |
| F9 | A fence without a language, in Hebrew, with digits | It wraps, from the right, one color | `QuietCodeLook`, `MarkdownText` | `QuietChatSmallRulesTests` | app P |
| T2 | Send a Swift fence | In the message's own color | `QuietCodeLook` | by hand | app P |
| P19 | A table with Neuschwanstein in a narrow column | The word whole, the table fading at the edge | `QuietCodeLook`, `MarkdownText` | `QuietTableWordsTests` | app P |
| F2 | A job that answers in JSON, delivered to a bot's chat; also after the chat is opened again | One line with the job's name | `QuietHostNotes`, `ChatView` | `QuietHostNotesTests`, `QuietHostNotesPartsTests` | app P |
| F3 | Open a Feed run from the chat within seconds of a launch | The list, not a plain answer | `QuietDigestSource`, `QuietTaps` | `QuietHostNotesTests` | app P |
| F4 | A handed-out task that comes back while the bot is busy | One card, one line | `QuietHostNotes` | `QuietHostNotesTests` | app P |
| P22 | A voice message sent right after a job's report | Its own bubble, with its words and its file | `QuietHostNotes.pieces` | `QuietWordsInAReportTests` | test |
| P23 | A task handed to another bot; a message with a bot's mention | No rule for the bot under it, in the bubble or the card | `QuietBotNotes`, `CronReportCard` | `QuietBotNotesTests` | app P |
| P10 | Two turns hours apart folded in one | The time of the work, not "9h 5m" | `QuietWorkedTime` | `QuietWorkedTimeTests` | app P |
| P11 | A short reply under a sent message, scroll back a little | No jump button | `TranscriptScroller` | `QuietJumpButtonTests` | app P |
| P24 | Duo open, keyboard up, tap a reply's words | It closes, nothing is selected | `QuietRowTap`, `TranscriptView` | `QuietRowTapTests` | app D |
| P26 | Long-press 60 lines; push the greeting's picture up | The first 360 pt at full size; the picture goes before the name | `QuietBubbles` | by hand | app P |
| P14 | A picture deleted on the host | "Image unavailable", and a tap asks again | `QuietPictureRetry` | by hand | app P |
| R5, R6, R7 | Send from 800 pt up; send while another waits; send as a reply ends | As J1. They were races nobody could stage | `QuietSendLanding`, `TranscriptScroller`, `TranscriptView` | `TranscriptScrollerTests` in part | read |

### Without a network

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| O1 | Cut it with a chat open | The banner, no Sign In | `OfflineChatBanner` | `QuietReconnectPaceTests` | app P |
| V6 | A host that refuses the sign-in | Sign In is there | `OfflineChatBanner` | `QuietReconnectPaceTests` | test |
| O2, V4 | Open the app with the network cut, bring it back; leave it cut for 5 min | Back within 15 s; tries at 5 s, then further apart, and nothing flickers | `QuietReconnect`, `AppState+Connection` | `QuietReconnectPaceTests` | app P |
| O3 | Cut it 5 s into a turn of 30 s | "Working for" until Hermes was read again | `ChatRowState`, `QuietReconnect` | `QuietCutTurnTests` | app P |
| O4 | Cut it and tap another chat | Its copy in 0.6 s, under its name | `AppState+Quiet` | by hand | app P |
| O5 | Goals and Ideas while loading, and cut | A line, not an empty page | `QuietGoalsPage`, `QuietIdeasPage` | by hand | read |
| O6 | Retry while cut | Nothing changes | `QuietReconnect`, `AppState+BotMode` | by hand | app P |
| O7 | Cut and bring back | One step of 32 pt is left, no back and forth | the same | by hand | app P |
| O8 | Cut it and wait | "Can't reach Hermes" by 8 s, not "Synchronizing" for 40 s | `QuietReconnect` | by hand | app P |
| X5 | Cut it with text at the top | The banner stands on a ground of its own, with no text through it | `ChatView` | by hand | app P |
| N2 | New chat as the connection drops | No "failed to load" for what lasts under 3 s | `QuietLateError` in `QuietReconnect` | by hand | read |

### iPhone Duo

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| F7 | DU1 and DU2. Every button needs a name for the menu: a button that is drawn by the page and not a `Label` is left out of it without a word. One glass for all three was tried and taken back | DU1 and DU2 | `QuietBarMenuEntry` in `QuietBarItems`, `QuietRootView`, `V2VoiceButton` | by hand | app C |
| F8 | DU4, with a long name | The face moves aside | `QuietAvatarHeader` | `QuietFaceBesideBarButtonsTests` | app D |
| R11, R12 | Turn and fold with something unread | The dot is in place; the keyboard's top follows | `QuietBarItems`, `TranscriptScroller` | by hand | app D for the keyboard |

### Pages, settings and search

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| P1 | Tap the bot's face, in its middle | Its page; the chat doesn't scroll | `QuietRootView` | by hand | app P |
| P2 | A Feed item whose text starts with its heading | The heading once | `QuietFeedModel` | `QuietChatSmallRulesTests` | test |
| P3 | Cover: open Search, close it | One X, one tap | `QuietSearchSheet` | by hand | app P |
| P4, P5 | A bot with something unread in the bots' menu; the sidebar with the keyboard up | A small dot; the bar stays under its rows | `QuietBotMenu`, `QuietSidebar` | by hand | read |
| P8 | Search a word that only a tool returned | The chat's title, without the tool's words; no `**` or `\n` in what is shown | `QuietSearchTidy`, `SessionContentSearch` | `QuietSearchTidyTests` | app P M |
| P9 | Read the chat with VoiceOver, or `qa.sh do … tree` | No `release_date` | `DashboardTicketBridge` | by hand | app P |
| P15 | The largest text size, the sidebar | Names on one line, icons as large as the words | `QuietSidebarIcon` in `QuietSidebar` | `QuietSidebarIconTests` | app P |
| P16 | iPhone: the sidebar > Library | Back, and no tab bar | `QuietRootView` | by hand | app P |
| P17 | Settings > Voice > a page > Back, Back | Quiet's Settings | `QuietSettingsSheet` | by hand | app P |
| P18 | Feed > Discuss, type | After the seeded words | `ComposerBar` | by hand | app P |
| P20 | A job named `evening-news-digest` | "Evening news digest" | `QuietJobName` | `QuietJobNameTests` | app M |
| P28 | Pin an app that was never opened, open it | Its own icon from then on | `QuietAppCovers` | `QuietSidebarIconTests` | app P |
| R8, R9, R17a | Like a card, or open the Library or Connectors, and switch server at once | Each on its own server | `QuietDigestModel`, `QuietAppCovers`, `QuietServersModel` | by hand | read |
| R10a | Change a setting with the network cut, and bring it back | It reaches the other device | `QuietSettingsSync` | `QuietSettingsSyncTests` in part | read |
| R10b, R10c, V9 | Two devices setting up Feed at once; a job's delivery changed by hand | One job; only the bot's chat is taken out of `deliver` | `QuietDigestSource` | `QuietAfterReviewSmallRulesTests` | test in part |
| R10f, R17e | Back during a slow open; tap Run now twice | No extra page; one run | `QuietChatTrail`, `QuietGoalsPage` | by hand | read |
| R17f | Switch server while old lists are being gathered | Nothing is written to the other server | `QuietDigestSource` | `QuietPagesTests` | test |
| R16, R17b | The bot's browser asks for a password; fold as it is typed; put its keyboard away | The words stay until used; the keyboard stays away | `QuietBrowserPage`, `QuietBrowserViewer` | by hand | read |
| R17c | Resize the browser's page quickly, or fold during it | The last size wins | `QuietLatestOnly`, `QuietBrowserViewer` | `QuietLatestOnlyTests` | test |
| R10g, R17d | A voice link while a chat opens; two taps on the call button | No recording elsewhere; one call, whose screen stays | `AppState+Quiet`, `AppState+VoiceConversation` | `AppStateVoiceCapabilityTests` for the second | test in part |

### Live Activities and widgets

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| R10e | LI2 | LI2 | `QuietLongTurns`, `LiveTurnActivities` | `QuietShortReturnTests` | test; needs a device |
| R10d | Switch server during a turn | The widget shows the server chosen | `QuietWidgetFeeding` | by hand | read |
| C1 | A turn, watched with Instruments | The widget's file is read once in 3 s, not four times | `QuietWidgetPublisher` | by hand | read |

### Mac

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| M1 | Drag the window's corner | 880×520 and up | `QuietMacScenes` | by hand | app |
| M2 | MA2. Back, New Chat With and the Bot menu were missed the first time | MA2 | `QuietMacCommands` | `test_quiet_mac_menus.py`: no item uses a window's actions itself | app |
| M3, V1 | MA6 and MA7. It was called fixed three times before it was: check six places, and two letters 3 ms apart | MA6 and MA7 | `QuietMacKeys`, `TranscriptView`, `QuietMacKitMain` | `QuietMacPanelsTests` for which keys write | app |
| M4 | MA8 | MA8 | `MarkdownSelectionCoordinator` | by hand | app |
| M6, M7, M8, M9 | Read the menus. The tab and AutoFill items are AppKit's, added after the app's | MA3 | `QuietMacMenus`, `Config/Mac/Info.plist` | by hand | app |
| M10 | Settings in German: Voice | "Dieser Mac" | `Config/Mac/QuietMac.xcstrings`, `scripts/quiet-mac-wording.py` | `test_quiet_mac_wording.py` | app |
| M11 | Right-click a message | No empty row | `QuietBubbles` | by hand | read |
| M13 | Drop `a.png`; attach five files | "a.png"; the row scrolls | `ComposerPasteTextView` | `QuietChatSmallRulesTests` for the name | test |
| M14 | MA9, with a drag from Finder that rests for 0.8 s | Attached at all 8 places. Before the last fix, at 2 of 6 | `QuietMacDrop` | by hand | app |
| M15 | ⌘Q, then look for the process | Gone in 2 s | `QuietMacMenus` | by hand | app |
| M20, M21, M22 | MA11 and MA14 | MA11 and MA14 | `QuietMacRootView`, `ImageGalleryViewer`, `QuietMacSettings` | by hand | app |
| P27 | Ten lines in the field; point at a table; the bot's panel; a sheet | Fading lines; Copy past the corner; "Ask me first" on one line; no grabber | `ComposerBar`, `QuietCodeLook`, `QuietModelSections` | `QuietTableCopyTests` for the table | app |
| V3 | Bot > New Bot… | The sheet. It closed the app, in an older build too | `QuietMacRootView` | by hand | app |
| V5 | Look at the call button | Round glass | `V2VoiceButton` | by hand | app |

### Apple Watch

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| W2 | WA10 | WA10 | `QuietWatchHome` | by hand | read |
| W3, W4 | An error, and a long reply, in a chat | Over the buttons, nothing through them | `QuietWatchChat` | by hand | app for W4 |
| W5 | WA6 | WA6 | `QuietWatchWords` | `QuietPagesTests` | test |
| W6, W7, W9 | WA7 and WA8 | The reason is said, and Type and Talk look off | `QuietWatchChat` | by hand | app for W7 |
| W8 | WA5 | WA5 | `QuietWatchRules` | `QuietWatchRulesTests` | test |
| W12 | WA7; WA1 | WA7; WA1 | `QuietWatchKeep`, `QuietWatchModel` | `QuietWatchKeepTests` | app |
| W13 | WA2 | WA2 | `QuietWatchHome` (`QuietWatchSizes`) | by hand | app, 40 mm |
| W14, W15 | The iPhone's Apple Watch settings; VoiceOver on the Watch over a chat | Quiet's app is what they tell of; no faces behind the chat | `WatchSettingsSection`, `QuietWatchHome` | by hand | read |
| W16, W17, W18 | WA4 and WA9 | WA4 and WA9 | `QuietWatchModel`, `QuietWatchChats` | `QuietWatchRulesTests` in part | test in part |
| W19 | Close the chat and watch the log | No look 30 s later; faces asked for every 6 h | `QuietWatchModel` | by hand | read |

### Found by the second review

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| Y1 | RE13, or the sample chat of `-QUIET_UI_TEST_CARDS` | The file and the words after it stay in the report. Only what Hermes read for the person's own message (a file's size, a recording's words) starts their bubble | `QuietHostNotes.pieces` | `QuietWordsInAReportTests` | app P |
| Y2 | KB9 | KB9. The second tap in a field closed the keyboard | `QuietRowTap`, `TranscriptView` | `QuietRowTapTests` | app P D |
| Y3 | PG8 with a word both said and returned | The chat is found. Hermes answers with one message a chat, and the chat was dropped when that one was a tool's | `QuietSearchTidy` | `QuietSearchTidyTests` | test |
| Y4 | MA15 | MA15. The drop took the app's own drags | `QuietMacDropRule` in `QuietMacDrop` | `QuietMacDropRuleTests` | app for the sidebar, test for a page |
| Y5 | RE15 | RE15. The page went blank for a quarter of a second | `TranscriptScroller` | `QuietChatOpenTests` | app P |
| Y6 | Leave a chat within half a second of opening it, for an empty one | The empty one shows at once | `QuietChatSettle` | `QuietChatSettleTests` | test |
| Y7 | DU9 | DU9 | `QuietBarItems`, `QuietRootView` | by hand | app C |
| Y8 | RE14 | RE14. Allow could be pressed under the tabs | `QuietRowTap`, `TranscriptView` | `QuietRowTapTests` | app P |
| Y9 | Delete a bot's main chat on the host, then launch | The bot's next main chat; it isn't asked for at each launch | `ChatResumeCoordinator`, `AppState+Reconciliation` | `QuietForgottenChatTests` | test |
| Y10 | In a bot's activity, two files of one job with the date in digits in their names | Each name keeps its date | `QuietJobName` | `QuietJobNameTests` | test |
| Y11 | A turn with a tool Hermes gives no duration for, some minutes long | "Worked for" counts it | `QuietWorkedTime` | `QuietWorkedTimeTests` | test |
| Y12 | Tap a bot's call button, and another bot's before the first is up | The second bot's call | `AppState+VoiceConversation` | `GPTLiveVoiceTests` | test |
| Y13 | LI2, with the connection gone as the app is left, and back a minute later | Hermes is asked then, and the card goes | `QuietLongTurns` | `QuietWaitsTests` for the waiting | test; needs a device |
| Y14 | MA16 | MA16. The upload was cut off after a second and a half | `QuietSendsUnderWay`, `QuietMacMenus` | `QuietWaitsTests` | test; that Quit still ends the app, app |
| Y15 | Sign out on the iPhone while the Watch waits for a chat's answer | Nothing of that account is kept | `QuietWatchModel`, `QuietWatchKeep` | `QuietWatchKeepTests` | test |

### Found by the third review

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| Z1 | WA13 | WA13. The chat stayed on "whichever bot is open on the iPhone", and the message went there | `QuietWatchPlace`, `QuietWatchModel`, `QuietWatchChats.bot` | `QuietWatchRulesTests`, `QuietWatchMainBotTests` | app, with a made-up iPhone and no sound |
| Z2 | A recording that fails on the Watch, then a message from the iPhone | "Not sent" stays. It went with any message of the person's | `QuietWatchRules.went`, `QuietWatchOutbox` | `QuietWatchOutboxTests`, `QuietWatchRulesTests` | app, as Z1 |
| Z3 | WA14 | WA14. It said "Nothing was sent", and a second try was a second message | `QuietWatchOutbox`, `QuietWatchModel` | `QuietWatchOutboxTests` | app, as Z1 |
| Z4 | WA15 | WA15. The iPhone keeps the dashboard's id through a sign-out, and it was all the Watch heard | `QuietWatchSignOuts`, `QuietWatchKeep` | `QuietWatchMainBotTests` | app for the Watch, as Z1; test for the iPhone |
| Z5 | SM1 on a slow connection | SM1. The side chat's id arriving ended the launch's cover | `QuietComingChat` | `QuietLaunchCoverTests` | app P, with the sample chats held back |
| Z6 | VoiceOver, or a tap on the chat, in the moment a chat picked in the sidebar slides in | Neither reaches the chat that isn't drawn | `ChatView`, `quietHidesChat` | `QuietHiddenChatTests` | test. No touch got through before it either |
### Found by the review of the Mac's panels

`host` is the made-up Hermes of the tests (`QuietPanelHost`), not a real one. The test names are in `QuietMacPanelChatsTests` unless
another class is named.

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| Q1 | MP1; a bot removed, another Hermes, a sign-out, a list that comes late, each with words in the field | Another's words are never in the field nor sent, and wait with their own | `QuietKitOwner`, `QuietQuickChat`, `QuickPanel` | testTheWordsOfABotThatGoesAreNotTheNextOnes, testWordsTypedOnOneHermesDontGoToTheOthersBotOfTheSameName, testASignOutTakesTheWordsAndTheAnswerAlong, testAListThatComesLateDoesntGiveTheWordsToAnotherBot, `QuickPanelTests` | host |
| Q2 | The same with an answer on its way, a file, a side chat, or a send that fails after the switch | Each stays with its own | the same | testAnAnswerFromOneHermesIsNotShownOnTheOther, testAMessageThatFailsAfterTheHermesChangedWaitsOnItsOwn, testASideChatIsNotCarriedToTheOtherHermes, testFilesStayWithTheBotTheyWereDroppedFor | host |
| Q3 | `/help`, `/new` and a skill in Quick Chat | What it prints, or "Done.", or the answer of the turn it began | `QuietQuickChat.deliver` | testWhatACommandPrintsIsTheAnswer and the four after it | host |
| Q4 | MP2; "ok" in a chat with an older "ok" | The answer to this one | `QuietQuickAsk`, `QuietQuickAnswer` | testTheAnswerToTheSameWordsAsBeforeIsTheNewOne, testAMessageBehindARunningReplyShowsItsOwnAnswerAlone, `QuietMacPanelsTests` | host |
| Q5 | ⌘N in Quick Chat, in a side chat too | A new chat, never the main one | `QuickPanel` | `QuickPanelTests.testCommandNIsAlwaysANewChat`, testNewChatAskedForInASideChatIsAnotherOne | test |
| Q6 | MP4 | MP4 | `QuietChatWaits`, `QuietMenuChat.look` | testAnApprovalAnsweredWhileTheLineWasDownIsNotAskedAgain, testTheIconDoesntWaitForWhatWasAnswered, testAnApprovalOutlivesAToolThatEndsBesideIt | host |
| Q7 | The camera in Quick Chat while an answer streams | The whole answer once the panel is back | `QuickPanel.comeBack` | `QuickPanelTests.testTheWholeAnswerIsThereWhenThePanelComesBack` | test |
| Q8 | Words in the menu bar's window, then another bot in the main window | They stay, and go to their bot | `QuietPanelComposer` | testTheMenuWindowsWordsDontFollowTheMainWindowsBot | host |
| Q9 | MP3 | MP3 | `QuietLostSends`, `QuietPanelChats.verdict`, `QuietMenuField` | testALostConfirmationIsNotOfferedAsUnsent, testALostConfirmationIsNotJudgedByTheMainWindowsOldRows, testAMessageThatTrulyNeverCameIsGivenBackOnceThatIsKnown, testALostFirstMessageNeverMakesASecondSideChat, testAMenuMessageThatMayHaveGoneIsSaidAndNotOfferedAgain, testAMenuMessageThatNeverCameIsBackInTheFieldItself, testWordsInTheMenuWindowsFieldStayThereThroughADrop | host; app with `-QUIET_UI_TEST_ANSWERS` |
| Q10 | A bot made a moment ago, never opened, in both panels | It answers; the main window stays where it was | `QuietPanelChats.firstChat` | testABotsFirstMessageMakesItsMainChatAndLeavesTheOpenOne, testABotWithNoChatYetGetsOneInTheMenuWindow | host |
| Q11 | MP8; ⌘C as a hot key; an answer read in the panel; a `/new` on the phone just before Return; a display unplugged with the panel open; three chat windows | Return waits for the file; refused; no dot for it; the new chat; the panel whole on the display left; the panels take no window's place | `PastedFiles.Arrivals`, `QuietHotKey`, `noteSeen`, `QuietPanelChats.open`, `displaysChanged`, `quietChatWindowCount` | testReturnWaitsForAFileOnItsWay, `QuietMacPanelsTests`, testAnAnswerReadHereIsNoNews, testAMessageGoesToTheMainChatThereIsAsItIsSent, `QuickPanelTests`, testThePanelsAreNoChatWindows | host |

### Found when the cards, the email and the panels came together

The tests are in `QuietMacPanelAnswersTests`, on the made-up Hermes, unless another class is named.

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| N1 | MA28, MP10 | The tap did nothing, or wrote the open chat's rows | `QuietPanelAnswers`, `QuietChatWaits`, `QuietApprovalRow` | the first seventeen, testAChatOpenedWhileItWaitsSaysSo | app Mac with `-QUIET_UI_TEST_ANSWERS`; host |
| N2 | MA29 | It had a card whose button did nothing | `AppState.quietCard` | testWhatCantBeAnsweredHereIsNoCard | app Mac; test |
| N3 | MA30 | The answer folded by the open chat's words | `QuietCardAnswers`, `ChatRowState` | testAnAnsweredCardFoldsByItsOwnChatsWords, testRowsWhoseButtonsAreTheOpenChatsTakeNoTaps | app Mac; host |
| N4 | MA31, MP11 | The draft was asked for in the open chat, and the open chat's bot was told | `QuietMailHost`, `QuietMailRow`, `QuietMenuChat.tellAboutMail` | the six on emails | app Mac; host |
| N5 | Open on an email's file in the menu bar's window | The preview stood behind it | `MenuBar.raisePreviews` | none | app Mac |
| N6 | Delete the app, sign in, open a side chat, and launch in airplane mode before the bots were ever read; then turn it off | The side chat stays. It moved to the main chat | `QuietComingChat.endedBeforeTheBotsCame`, `landOnMainChat` in both shells | `QuietLateBotsTests` | app Mac with `-QUIET_UI_TEST_LAUNCH nobots`; test for the iPhone |

### Found by the fourth review

| Id | To bring it back | Expect | Code | Test | Seen |
| --- | --- | --- | --- | --- | --- |
| Z7 | WA16 | WA16. What was heard was in memory alone, so the Watch kept "Not sent" beside the message. The words stay on the iPhone for a day at most, ten of them, and go at a sign-out | `QuietWatchTaken`, `QuietWatchChats`, `QuietWatchOutbox` | `QuietWatchTakenTests` | app for the Watch, as Z1; test for the iPhone |
| Z8 | SM1 with the bots or the main chat's open taking more than six seconds; NE9 | SM1, NE9. A clock of six seconds showed the side chat, and the main chat took its place. The title and Send were the side chat's meanwhile | `QuietLaunchCover`, `QuietComingChat` | `QuietLaunchOutcomeTests`, `QuietLaunchOutlookTests` | app P, with the sample chats held back 13 s, and without a connection |
| Z9 | WA17 | WA17. An older Watch app was told of the dashboard alone, which outlives a sign-out. A newer one sent "nobody" to an iPhone app that takes it for the bot open there | `QuietWatchKeep`, `QuietWatchRules.isNamed` | `QuietWatchOtherVersionTests` | app for the newer Watch, as Z1; test for the older |
| Z10 | Close Conduit right after Send on a draft with a file, open it on the same chat, and stay there | The draft waits again with its file, and Send works. The card kept the draft as read before its turn was given back, so Send stayed off until the chat was left | `QuietMailCardModel.read`, `QuietMailOutbox.reconcile` | `testADraftCutOffInTheMiddleOfSendCanBeSentAgain` | test |
| Z11 | VO7 | The keyboard closed as the mic was held: a SwiftUI mask round the field had iOS move it to another view when anything else about it changed | `QuietFieldFade`, `ImagePasteTextView.layoutSubviews`, `VoiceMessageBar` | `QuietHoldToRecordUITests`, `QuietFieldFadeTests` | app P |

A launch's cover ends on what comes of the main chat. At most:

| The launch | The cover | At most |
| --- | --- | --- |
| The main chat is open, also as its saved copy | Nothing is hidden | At once |
| The person, a link, a notification or a call chose something | Ends | At once |
| The main chat is being opened, Conduit connects, or the bots are read | Stays | One minute for the whole launch |
| It connected after the open had given up waiting for that (15 s) | Asks for the main chat once more | The same minute |
| There is no main chat, or Hermes refused it | Ends, on the chat brought back | Half a second |
| Hermes is out of reach and the main chat isn't saved here | Ends, and the banner says so | Half a second |
| Nobody can say: the list of bots failed, or nothing connects | Ends | Six seconds of that |

A launch that ended out of reach before the bots were known stays on its chat when they come.

## How to run it

The tools are in `scripts/quiet-qa`, and its README has each command.

### The app

    xcodegen generate --spec project.quiet.yml
    xcodebuild build -project Conduit.xcodeproj -scheme Conduit -configuration Debug \
      -destination 'platform=iOS Simulator,id=<simulator>' -derivedDataPath <folder>

`ConduitMac` and `ConduitWatch` are the other two schemes; the Mac's settings are in `README.md`. Build all three after a
merge. A Mac build with your team signed in shares its bundle id, its sign-in and its window with the installed app.

- **With a host:** sign in by hand once. Most of the checklist needs a real Hermes.
- **Without one:** the sample chats in `README.md` are enough for the layout of SM3, SM8, SM11, SM12, RE1 to RE5, RE13, RE14, KB9,
  DU1, DU2, VO6 and ST3.
- **A signed-in app is real:** `tapel Delete` or `tapel Allow` presses the first thing of that name, on the host too.
- **Duo:** `hinge 0` folds, `hinge 3.14159` opens, `sideways` and `upright` turn. Give the display to `shot` and
  `record`: 1 is the cover, 3 the inside. A picture of the whole device hides which of them turned.
- **Live Activities:** `qa.sh live` shows one or two beside the clock. A turn's own card was never seen on a simulator.
- **Watch:** `qa.sh pair`, again after each restart. Install the Watch app after it, and open the iPhone's app first.
- **Network:** `qa.sh launch`, then `qa.sh net`. Never turn the Mac's own network off for it.
- **Motion:** `qa.sh record`, then `frames pull` for the frames that matter. A screenshot doesn't show a jump.
- **Mac:** drag files and type with real events: UI tests can't drop on a Catalyst window. Read menus through
  Accessibility. Don't test while someone is using the Mac.

A fix is checked once the same steps fail without it. Three of the fixes above were called done because the check could
not fail: the cursor had never left the field (M3), one drop of many was tried (M14), and the inside of a Duo was looked
at for the cover's turning (L5).

### The tests

    xcodebuild test -project Conduit.xcodeproj -scheme Conduit \
      -destination 'platform=iOS Simulator,id=<a simulator made for it>' -only-testing:ConduitTests
    xcodebuild test … -only-testing:ConduitUITests
    xcodebuild test -project Conduit.xcodeproj -scheme QuietMacKitTests -destination 'platform=macOS,arch=arm64'
    python3 scripts/check-feature-map.py --repo-root .
    python3 scripts/check-guides.py --repo-root .
    python3 scripts/check-l10n-coverage.py --repo-root .
    python3 scripts/plan-tests.py validate --repo-root . --baseline scripts/test-timings.json
    CONDUIT_CI_SKIP_BASH_WRAPPER_TESTS=1 python3 -m unittest discover -s scripts/tests -p 'test_*.py'

- Use a simulator without your sign-in, and erase it before the UI tests: what an earlier run left in the app makes
  more of them fail.
- "Executed 0 tests" and "TEST SUCCEEDED" together mean the name was wrong. A test may sit in an extension in another
  class's file: `AppStateVoiceCapabilityTests` is in `GPTLiveVoiceTests.swift`.
- Compare the names that fail, not their number.

### Failures that are known

They fail on Quiet before these rounds too (`quiet/main` of 29 December 2026), with Xcode 27.3 on an iOS 27.3 simulator,
as of 1 January 2027. None was looked into here. A name that isn't below is new.

**Unit tests**, 46 of about 13,800. `SessionPresentationCacheTests` fails now and then.
`NotificationCopyTests.testReadsAreSharedWithTheUsersOtherDevices` isn't in the list and mostly fails: 17 of 20 runs alone,
and 2 of 3 before these rounds. It takes the first request sent for the one it waits for, and another can come before it.
`testANotificationOpenTheUserNavigatedAwayFromStandsDown` and `testAPopOrARoomChatTheUserOpenedStandsARouteRetryDown`
passed in the last whole run.
`AppStateVoiceCapabilityTests.testASecondTapLeavesTheFirstCallsScreenInQuiet` failed now and then on a busy Mac: it counted on
40 ms being short. Since 2 January it waits for the first call to ask, as the test after it does.

With the published mail plugin the whole suite ran 14,051 tests and 45 names failed, 44 of them known. The other,
`CarPlayTransportRecoveryTests.testAnUnchangedPathReportDoesNothing`, heard a change of the Mac's own network, and passed five
times of five with its class alone.

After cards and email the whole suite ran twice, about 13,860 tests each. Every name that failed in both is below. In the
second, on a busy Mac, `AppStateVoiceCapabilityTests` failed `testASecondTapLeavesTheFirstCallsScreenInQuiet` and
`testASecondTapOnAnotherBotIsThatBotsCallInQuiet` as well: the sample call didn't start within ten seconds. Both passed in
the first, in two runs of that class alone afterwards, and in the whole runs after the two reviews of cards and email: 13,891
and 13,903 tests, 43 names each, all of them below.

With the cards, the email and the panels together: 14,040 tests, 47 of these names, and 38 more once the simulator couldn't start
its microphone: the Mac was locked by then. "RPC timeout. Apparently deadlocked" in the log is that. It ended the app twice, and the
tests after it had no window. On a simulator made anew 35 of the 38 passed. The three that wait for a microphone did not, still
on the locked Mac: `testEnablingMemoryThroughSettingsMidTurnExcludesEarlierWords`,
`testGPTLiveReconnectFailsFastOnTerminalHostRefusals` and `testSessionReadyAndReconnectReconcileCommittedLocalLiveMode`. They
passed in the run before, on the same voice code.

After the plugin's own review: 14,042 tests, 45 names, all of them below. `QuietMailUITests` failed once right after it, in the same
simulator: the sample's Send never came up in the first launch. It passed in the four runs that followed.

After the two checks of that: 14,046 tests, 44 names. 43 are below. The other is
`QuietPagesTests.testTheMailPluginIsInstalledAtTheCommitThisBuildGoesWith`, which is red on purpose from when `mailIsPublished` is on
until `mailCommit` is filled in. With a commit there it passed.

    AppStateChatResumeTests (34): testANotificationOpenTheUserNavigatedAwayFromStandsDown,
        testAPopOrARoomChatTheUserOpenedStandsARouteRetryDown, testAPushCardAfterTheLiveCardIsSupersededToo,
        testAReconnectResumesTheOpenChatWhileItsBotsAndListAreStillOut,
        testAReconnectWithNoChatOpenAsksForItsBotsBesideTheList, testARouteRetryAfterTheUserNavigatedAwayStandsDown,
        testAWaitsNotificationByRuntimeIDRevealsTheChatItOpened, testAWaitsNotificationOpensOnItsCard,
        testBehaviorChangeDuringReconnectHandsOffToOnePreserveCurrentRetry,
        testBehaviorChangeDuringReconnectHandsOffToPreserveCurrentSynchronization,
        testCallFromHermesForAnotherProfileStillSwitchesDuringItsCall,
        testChatLinkStopsBeforeTheProfileSwitchWhenACallStartedMeanwhile,
        testConfirmedAliasNotificationDecisionSurvivesRotatedRuntimePromotion,
        testCrossProfileCallOpenKeepsItsTransitionUntilTheChatLaysOut,
        testCrossProfileCallOpenThatGivesUpAfterTheSwitchReleasesTheViewport,
        testExistingDurableCacheGainsNotificationApprovalUnderDurableKey,
        testNotificationClarifyDecisionSurvivesOpenAndRendersAnswerable,
        testNotificationDecisionSurvivesOpenWhenNotifiedSessionIsActive,
        testNotificationDecisionWithMismatchedSessionKeyIsNotRecorded,
        testNotificationOpenCommitsAdmittedRuntimeDurableEvidenceToSharedIndex,
        testNotificationOpenLaidOutDuringItsContextRefreshStillOpened,
        testNotificationOpenRetryAfterAnEarlierRefusalStaysRetryable, testNotificationOpenThatFailsOnTheWayIsRetried,
        testNotificationWaitsForTheCallBeforeTheProfileSwitch,
        testNotificationWithExplicitDurableIdentityOpensDurableConversationWithoutCatalog,
        testOlderNotificationCleanupCannotClearNewerNotificationBusyState,
        testOpeningAnotherChatTakesDownTheChatsModelAndContextSheets,
        testPushedBatchClarifyDecisionRendersOneCardWithAllQuestions,
        testRuntimeOnlyNotificationUsesConfirmedIndexAliasWhenCatalogOmitsRuntime,
        testStaleDualIdentityNotificationIsRejectedWithoutPoisoningIndex,
        testStaleNotificationContinuationCannotSupersedeNewerSessionTransition,
        testSuspendedLatestActivityReconnectWithoutComposerInteractionStillRestoresNewest,
        testSuspendedReconnectWithoutComposerInteractionStillRestoresSavedSession,
        testUnknownRuntimeNotificationDoesNotReinterpretAsDurableConversation
    AppStateSessionCompressTests (2): testEditAndResendReadsTheChatByItsStoredIDWhenTheOpenOneHasARuntimeID,
        testEditAndResendRewindsToThatMessageAndPutsItBack
    ChatTypographyTests (4): testChatSettingsShowTheKeptDisplaySettingsUnread,
        testChatSettingsShowTheKeptOpenThinkingChoiceUnread, testChatSettingsShowTheKeptOpenToolCardsChoiceUnread,
        testTheLastDisplayPreferencesHoldBeforeTheConfigIsRead
    CompactResumeTranscriptTests (1): testTransientHistoryFailuresSurfaceWithoutLegacyResume
    PinnedRepliesTests (1): testPinsGoOnlyFromTheDashboardTheyWereDroppedOn
    SessionPresentationCacheTests (1): testAStoreWithTheSameBytesIsntWrittenAgain
    SidebarLayoutTests (1): testAReadLedgerKeptForTheWholeAppMovesToTheFirstDashboardsOwnKey
    WatchMemoryConsentTests (1): testNilConnectionOffTargetsOnlyTheOriginalWatchGatewayAndMode
    WorkstreamsGuideTests (1): testItComesUpInAChatAtRestAndGoesForWords

**UI tests**, 18 of 52:

    ConnectionRepairUITests (6): testBrowserSignInSheetCancelReturnsToReview,
        testFailedActivationShowsClassifiedFailureAndForcesFreshTest,
        testFailedConnectionOffersRepairSeededWithTheCurrentURL, testInteractiveRepairOffersSignInToReconnect,
        testNativeRepairTestsReconnectsAndReturnsToChat,
        testRepairWithoutCredentialsStopsAtCredentialsRequiredAndRoutesToEntry
    ConnectionSetupSettingsUITests (3): testInteractiveSignInOutcomeFromSettingsOffersDoneAndDismissesSafely,
        testNativeDashboardWithoutSavedCredentialsStopsAtCredentialsRequired,
        testSettingsConnectionSetupEditsTestsAndAppliesWithoutTouchingTheSession
    ProfilePickerUITests (3): testReorderArrowMovesTheProfileLater, testTappingTheCardBodyInvokesSelection,
        testTappingThePhotoControlDoesNotSelectTheProfile
    StudioFilesUITests (1): testFilmChatFilesTakeTaps
    VoiceMessageLockUITests (4): testHoldAndLetGoSendsOnceAndSlidingAwayCancels,
        testLockedCancelSendsNothingAndTheNextRecordingWorks,
        testSlideUpLocksThenPausesResumesAndSendsOnceWhilePaused, testTapToRecordStopPreviewAndSendIsUnchanged
    WindowBackgroundPictureUITests (1): testCardWithAPictureSetStillTakesTaps

`LoginKeyboardUITests.testCloudflareFieldsAndConnectStayReachableWithKeyboardVisible` comes and goes: 6 failures in 12 runs of
the base. The last whole run, on a simulator made for it, failed on these 18 and that one. One made on a simulator that had
run tests before had 14 more, and every one of them passed on the new one or is that test.

**`scripts/tests`**, 8 of about 930:

    test_nightly_rerun: test_by_default_it_dispatches_the_overnight_nightly, test_backup_cron_runs_and_warns_when_the_timer_missed,
        test_backup_cron_runs_when_the_lookup_fails, test_backup_cron_skips_after_another_run_on_main
    test_check_sheet_environment: test_app_sources_inject_every_sheet_environment_object
    test_page_search_source_contract: test_only_screens_without_the_tabs_search_bare
    test_check_l10n_coverage: test_repo_catalog_covers_every_call_site
    test_check_hand_written_equality: test_the_repository_passes

**`check-l10n-coverage.py`** fails on 491 keys: Quiet's own words are in English alone. It was 301 before these rounds, 310 before cards, email
and the Mac's panels.
A new one is fine when it is Quiet's; an upstream one isn't. The other three checks pass.

## What was never tested

**Not in these rounds, on anything:**

- A call, a voice message, dictation and read-aloud with sound, on any device. The tests check the rules around them.
- CarPlay, the alarms, Apple Health, Focus, motion and location.
- A tapped notification (LI4), and a push that arrives while the app is open. Rules by test.
- Approving or refusing a tool, Edit and send, the question, login and plan cards on a real host: it ran everything without
  asking. Their buttons and fields were pressed in the sample chat.
- Making a goal or a feed, liking and declining, Run now: they change the host.
- The bot's browser at work (PG9): none was running.
- Dragging inside a Library app or a web page on a Mac, and a file dropped on a page's own place for files (MA15). The
  rule has a test. Reordering pinned apps was tried.
- ⌘Q during a slow upload (MA16). The waiting has a test.
- Widgets on a Home Screen (LI5), and the controls on the Lock Screen and in Control Center. What they open was run by
  a launch argument (VO6).
- A Mac with Retina off, a second display, an external one unplugged, and sleep.
- Quick Chat and the menu bar's window with a real host, with ⌥⇧Space itself (a test build takes another key), opened at
  login, heard with VoiceOver, after sleep or a change of user, and with a picture pasted. They were run on sample chats
  in a debug build, which the timings are from: Quick Chat was on the screen 95 to 200 ms after its key. A lost
  confirmation, a message queued or steered, a second Hermes, a bot removed or without a chat, a reconnect in the middle of a
  turn and commands were run on a made-up Hermes in the tests alone. MP1 to MP9 are what to try first.
- An approval, a question or an email in the menu bar's window on a real host (MP10, MP11), and Touch ID before Send there.
- Typing with the cursor nowhere, with an input method that has a list of its own (Japanese, Chinese). Dead keys and Hebrew were.
- Long use: a day in the background, a chat left open for hours, a full disk.
- VoiceOver by ear. Names were read from the accessibility tree.
- A light-appearance pass over every page on the Duo and the Mac.

**Of cards and email (§24 of `PLAN.md`), which came after these rounds:**

- **What to try first on the real host,** in order of risk. Nothing of it was run:
  1. Does Himalaya's configuration hold the password, or a command that prints it? Settle that first (`HOST_CONTRACT.md`).
  2. One email to yourself from the iPhone, Hebrew in the subject, text and name. It arrives once and is in Sent once (SM17, EM10, EM13).
  3. Send, then switch chats at once (EM15).
  4. A PDF of some MB, then a draft with two files and one removed in Edit (EM16).
  5. Airplane mode during Send, then killing the app during Send. Look for a second email (EM6, EM7).
  6. The same draft on the iPhone and the Mac. Send on both (EM4), then with the iPhone asleep in the middle of it (EM21).
  7. An approval with a long command: scroll all of it, Allow once, and see that the next one asks again (CA8).
  8. Copy the Feed job's prompt on the host, open the Feed, and compare the two (PG12).
- **The plugin on your own Hermes, with a model that thinks.** It ran in a whole Hermes of 2026.9.24 in a container, with a model
  that says what a script tells it: installed by copying, from a git repository and by the app's own call, updated, turned
  off, removed, in the main bot and in a second profile; the routes behind a token and behind a password; drafts of the
  same chat, a compacted one, a side task, a branch and another chat; the hook; the files it takes and refuses; the agent
  and the app at one draft at once. This app's own code read a draft there, changed it, fetched its files, took the turn and
  sent it to the tests' mail server. Version 0.2.1 was installed there at one commit, by the command line and by the app's own
  call, over a 0.1 with drafts in it. What was pushed after that commit never ran, and the old drafts could be read, changed
  and settled. Three agents and the dashboard at a damaged store set it aside once and lost no new draft. Whether a real model picks the tool, fills in `reply` right and stops after one draft
  is known only with one (EM1, EM11). The settings page (EM23) was not opened against it.
- The plugin with a terminal in a sandbox (EM25): a test says where Hermes keeps the chat's files there. And on Windows, at all.
- Two devices and a send that takes long, or sleeps (EM20, EM21): tests stand in for both.
- **No email was ever sent to a real server.** Signing in, sending and keeping a copy were run against a mail server with
  TLS made for the tests, on this Mac. Apple's may answer otherwise. SM17 is the first real one: to yourself.
- Whether iCloud puts what is sent over SMTP in Sent by itself. Apple doesn't say. The app looks for the email there first, and
  adds it only when it isn't, so EM13 is the check.
- An email of the app's in another mail app, Hebrew above all (EM10), and a thread in Mail (EM11).
- A tap that reaches Hermes (`/boards/taps`), and the card Hermes shows after it. In the samples that tap fails.
- A Feed written by a real agent from the new prompt. Which cards it picks, and how often its pages have a picture, is
  known only after a morning's run (PG11). The shapes it is given were each read and drawn from samples.
- Cards on an iPad, and two chats side by side: the one beside shows an answered card whole.
- Face ID before Send. VoiceOver by ear over either.
- The password in its own Keychain group on a Mac with a signed build. A test moves one between two groups on the simulator. Of the
  signed Release, `codesign -d --entitlements -` names `….mail` for the app and for neither extension, and
  `QuietMacKit.bundle` has none of its own; no password was kept with it.
- A device that locks as a card is drawn (EM19): a test stands in for the locked Keychain.
- None of the ways in `HOST_CONTRACT.md` to keep an agent from Himalaya's password.

**Needs a real device:**

- **The Live Activity of R10e.** Start a turn of three tools or 20 s and go Home: the card comes. Open the app for 2 to
  3 s and leave again: the card has to come back, and go within about 20 s of the turn's end.
- **The app killed as it is put aside (W1).** A simulator doesn't suspend this app, so it was not seen and nothing was
  changed. Settings > Privacy & Security > Analytics & Improvements > Analytics Data: look for a Conduit report with
  `0xdead10cc`. Leave the app for a minute and open it: the chat is there at once, with no launch screen. Lock the iPhone
  for a few minutes and open a chat on the Watch: it takes 2 to 3 s, not 7 to 10.
- **A Watch's taps, calls and Always-On**, and how long it waits for an iPhone in a pocket.
- **Scrolling a long chat** at 120 Hz, and the heat and battery of a long turn.
- **Holding a Duo's cover sideways while opening the app**, and folding it by hand.

**Known and left:**

- M16: for 0.2 to 0.5 s a Mac's window opens with the title in the middle. Three ways to hide it were tried; the first
  frame is drawn before UIKit moves the bar into the window.
- M23: one stall of about 0.4 s when a long chat of another bot is laid out for the first time.
- DU2: three buttons don't fit beside a Live Activity on the cover with the keyboard up, so Call and New chat are in a menu there.
- W10: the system's own code ends the Watch's widget extension when a control's intent can't be found, on a simulator.
- M10: about 100 of upstream's sentences about things a Mac doesn't have still say iPhone.
- Not seen again, and not explained: a right-to-left reply cut at the edge (F10), the chat bouncing as the keyboard
  closes (J3), a field that wasn't drawn (P13), and a Mac window off the screen (M19).
