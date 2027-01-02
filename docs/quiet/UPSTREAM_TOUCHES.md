# Upstream files Quiet changes

Everything else Quiet adds is in `Conduit/Quiet/`, `ConduitWatch/Quiet/`, `ConduitWidgets/Quiet/`, `ConduitTests/Quiet/`,
`Config/`, `QuietMacKit/`, `docs/quiet/`, `.github/README.md`, `host/`, `project.quiet.yml`, `scripts/quiet-sync-upstream.sh`, `Shared/DateOrder/QuietAppIdentity.swift`,
`scripts/quiet-mac-wording.py`, `scripts/quiet-qa/`, `Shared/WatchVoice/QuietWatch*.swift`, `Shared/Widgets/QuietWidgetData.swift`, `Shared/Widgets/QuietControlIntents.swift`, `ConduitWatch/Widgets/Quiet/` and the
`QuietAppIconPreview` set in the app's asset catalog. Each edit below is marked `QUIET:` in the
source, and does nothing while `quiet.enabled` is off, except the identity ones, which follow the bundle id, the two texts under
Contacts, the widgets and the Live Activity's look, and a Watch app that opens without starting a call. The Watch follows the
iPhone's switch.

List them again after a merge:

    git grep -n 'QUIET' -- ':!Conduit/Quiet' ':!docs/quiet' ':!ConduitTests/Quiet'

## Shell

| File | Change |
| --- | --- |
| `Conduit/Views/RootView.swift` | `QuietShell` (`QuietRootView`, or `QuietMacRootView` on a Mac) in place of `V2Shell`; the older drawer shell's handlers stay off; upstream's crash-report offer stays off |
| `Conduit/ConduitApp.swift` | Quiet's accent instead of the saved one, which is never written; Quiet's widget links, and the handler its controls' intent calls (`QuietControlRequests`); a tapped Live Activity settles its card; web links open in Safari's page inside the app (`QuietLinks`); a view (`ConduitRoot`) listens to AppState in the scenes' place, and the action that opens links is made once, so a change in AppState no longer draws every window whole |
| `Conduit/Services/AppState+OneChatTwoDevices.swift` | The bots are read again when Hermes says chats moved, as upstream does only on Bots Home: Quiet shows their dots everywhere and tells a read by their times (`QuietBotReads`) |
| `Conduit/Phone/PhoneSyncModels.swift`, `Conduit/Phone/PhoneSyncEngine.swift` | "Change without asking": this device's own switch that lets every change to the calendar, reminders, alarms and timers in without a card; the "Added" note stays for what was added |
| `Conduit/Services/Guests/RoomEnvelope.swift` | The latest time an envelope may carry fits a 32-bit Apple Watch, which the Watch app still runs on: upstream's literal alone doesn't compile there |
| `Conduit/Views/Components/HTMLPreviewBlock.swift` | Links in an agent's page open there too; a page takes its bubble's whole width |
| `Conduit/Views/ProviderSettingsViews.swift` | A provider's sign-in page still opens in Safari, with the code to type left in sight |
| `Conduit/Theme.swift` | A flat backdrop, with nothing drifting; `conduitAttention` and the fallback accent are Quiet's |
| `Conduit/Cards/RichChartView.swift`, `Conduit/Cards/RichInfoCardViews.swift` | A chart's palette and the heat scale name the system's orange (see below) |
| `Conduit/Views/AuxiliaryViews.swift` | Settings > Appearance: the switch back to Quiet, shown only in the full UI; the Context sheet has an X on a Mac (`QuietMacSheetClose`); named and palette oranges; settings that do nothing in Quiet are hidden (`QuietHiddenSettings`); one page of Settings can stand by itself |
| `Conduit/Views/LiveVoiceCallSheet.swift` | Live calls draw `QuietCallScreen`; the transcript leaves out its own status row |
| `Conduit/Views/VoiceConversationSheet.swift` | Classic voice draws `QuietCallScreen` too |
| `Conduit/Views/HealthSettingsViews.swift` | "Allow all" above the kinds of data |
| `Conduit/Views/V2/V2VoiceButton.swift` | A plain button in toolbars, so the Duo's strip stacks it, with its name, so the menu a short strip folds into lists it, and that name is "Call" in a chat; never disabled in a Mac's toolbar, which would keep it dimmed (`QuietMacToolbar`) |
| `Conduit/Info.plist`, `ConduitTests/InterfaceOrientationTests.swift` | Portrait alone for an iPhone, so one held sideways isn't started sideways and spun upright. What turns later is the app delegate's to say |
| `Conduit/Services/InterfaceOrientationGate.swift`, `Conduit/ConduitApp.swift` | A Duo's cover turns with the phone, which the list above would stop (`QuietDuoTurning`) |
| `Conduit/Services/DashboardTicketBridge.swift` | The hidden page that holds the sign-in shows the host's status as text: hidden from VoiceOver, page and all |

## Chat

| File | Change |
| --- | --- |
| `Conduit/Views/ChatView.swift` | Quiet's rows for agent, user, steering, system, streaming, approval and empty states; the chat left stays in sight a moment while another is on its way (`QuietLeftChatHold`); on a phone it isn't drawn while the menu slides off the one picked (`QuietComingChat`), and one that isn't drawn takes no touches and isn't read out (`quietHidesChat`); a launch that waits for the main chat says it is opening; flat cards; text size and font; the docks above the composer that the activity sheet covers are hidden; a question with choices is a bubble with dashed buttons (`QuietQuestionMessage`); thinking, tools, reviews, delegated work and a model change are one small line each (`QuietSteps.swift`); a work's result is said by the agent, and the note written once it was read is one line (`QuietWorkRead`); a report of the Feed's or the ideas' own job is one line that opens its page (`QuietDigestReportRow`); what the agent says between steps folds with them. Behind the composer and the bot's name is upstream's own soft edge, with nothing of Quiet's over it |
| `Conduit/Views/Components/PredictiveRow.swift` | Suggested replies leave the composer's strip; Quiet draws them in the last bubble |
| `Conduit/Cards/RichBoardCardViews.swift` | A board's follow-ups are the same dashed buttons; a callout has no tinted fill; a list's small picture is `QuietCardPicture`, which outside the Feed is the same `AsyncImage` |
| `Conduit/Cards/RichMediaCardViews.swift` | In the Feed a card's picture from the web loads by `QuietPictures`, which follows no redirect into the phone's own network |
| `Conduit/Cards/RichCardViews.swift` | A card is a bubble of the chat, or stands out from the reply's bubble it is in, and has the Feed's color there; an answered one is one line (`QuietAnsweredCard`) |
| `Conduit/Cards/RichInfoCardViews.swift` | No "From Hermes" line on a card without a source, a bubble's margins, a comparison as a list with details (`QuietComparison`), and weather symbols that show on a light bubble |
| `Conduit/Cards/RichComposedCardViews.swift` | A card's buttons in Quiet's style (`QuietCardButtons`), which are told when a tap is on its way, sent or failed; `send` and `tap` go out only when `QuietCardTaps.begins` says so, one a card at a time, and note which card they came from; a choice's menu in line with its label (`QuietCardPicker`). `tapState` and `tapped` are upstream's own lines, moved out of its row so that both styles use them |
| `Conduit/Views/ChatRowState.swift` | What was answered on each row's cards, read from the chat's messages (`QuietCardAnswers`), also in a chat drawn beside the open one |
| `Conduit/Views/ChatView.swift`, `Conduit/Views/ChatActivityRows.swift` | A board knows its row and its answers (`QuietBoardRow`); an email draft is a card of its own (`QuietMailCard`) and never folds with the steps |
| `Conduit/Views/ChatActivityRows.swift` | The "Worked for" line without a card; three dots while working; row spacing; the browser card under a turn's steps; open steps without a card; the number of tools; a message in between counts as work |
| `Conduit/Views/TranscriptLayout.swift` | Row spacing read when used rather than once; a finished reply starts at the height it had while streaming |
| `Conduit/Views/TranscriptView.swift`, `TranscriptModel.swift` | A row answers questions about its alignment without being laid out again; a streamed reply and the message it becomes change places in one pass; a Mac's chat takes a new width at once (`QuietMacWidth`) |
| `Conduit/Services/TranscriptScroller.swift` | Keeps the reader's place when the rows they are on fold, or come back under another id; the last message stays over the keyboard as it opens; a sent message stops close under the header (a row's gap under a Mac's toolbar, 26 pt under the bot's name on a phone, more as the text grows: `QuietHeaderRoom`), by its head whenever it fits the screen with room for the reply, and by its foot only when it doesn't; on a phone the chat keeps still from a send's tap, also as the keyboard leaves, until the message is in it, and then makes the one move (`quietWaitsForSentMessage`, `quietStillRoom`, `QuietSendLanding`) |
| `Conduit/Views/TranscriptView.swift` | The room under a sent message is laid out in the pass that adds the message, so it isn't drawn once at the end first; on a phone an animated move is the transcript's own, frame by frame on the keyboard's curve (`QuietGlide`) |
| `Conduit/Views/TranscriptView.swift`, `Conduit/Services/TranscriptScroller.swift`, `Conduit/Views/Components/SelectableTextView.swift` | On a Mac: a trackpad swipe UIKit read as far faster than it was glides only as far as it went (`QuietFlick`); rows out of sight keep their built views and the rows next to the screen are built while the chat stands still (`QuietRowPool`); an accessibility query during a scroll doesn't mount a row's text view. Everywhere: the button to the latest message stops a glide first (`quietStopFling`) |
| `Conduit/Views/SheetAboveAll.swift`, `Conduit/Views/Components/PictureCopy.swift` | Menus in the text's color (`QuietMenuItems`), as the note's menu in `ChatView.swift` |
| `Conduit/Views/Components/ComposerBar.swift` | One glass row: attach, field, and mic, Send or Stop; the mic records while held and dictates on a tap; a message being edited shows above the field (`QuietEditingBar`); the field stays under the recording bar, so the keyboard does too; a field left for another chat's goes at once; a send leaves the field itself in place, so the keyboard slides away, and tells `QuietKeptReplies` it is on its way; "Sending…" shows only for a send that takes a while (`QuietPatient`); a send tells `QuietSendLanding` it began, and the keyboard goes at the tap as upstream's; with Hermes out of reach the line over the field says so, not that it is synchronizing; New Chat's keyboard comes up at the tap, and the field is the new chat's and stays on while Hermes makes it (`QuietComingChat`, `quietKeepsTyping` in `ComposerPasteTextView.swift`) |
| `Conduit/Views/Components/ComposerVoiceMessageButton.swift`, `VoiceMessageBar.swift` | Only holding it records, from the touch on; plain, with white on the accent. A recording that isn't held, begun from the Lock Screen, a control, a link or with VoiceOver, has Send beside its Stop (`stopAndSend`, passed by `ComposerBar.swift`), and as many of its bars as fit. The bar is as tall as the mic beside it |
| `Conduit/Voice/VoiceMessageRecorder.swift` | Recording starts before the words' recognizer is ready, which then hears it all |
| `Conduit/Views/Components/ComposerPasteTextView.swift`, `ReturnKeyTextView.swift` | A picture dropped on the field keeps its file's name (`QuietDroppedName`), and the row of attachments shows its scroller (`ComposerBar.swift`); the caret's color, and its place in a Mac's empty field; one line of text sits in the middle of the field, whatever its size; no typing while a recording runs or goes out, with the keyboard kept |
| `Conduit/Views/SentBubbleDrip.swift` | A sent message fades in and rises a little (`QuietSentMessage`) |
| `Conduit/Views/OfflineChatBanner.swift` | Says Hermes can't be reached, and after a launch that the main chat isn't saved (`quietMissesMainChat`), and leaves Sign In out only for a Hermes with a sign-in kept that is merely out of reach (`quietIsOnlyOutOfReach`) |
| `Conduit/Services/AppState+Connection.swift` | `showsRecoveringConnection` stays false through Quiet's own tries behind the saved copy (`QuietReconnect`): the composer and the banner change once it has connected, not for each try |
| `Conduit/Services/AppState+ChatResume.swift` | Nothing is sent to a chat a launch keeps out of sight (`quietLaunchHidesChat`) |
| `Conduit/Services/AppState+Connection.swift`, `Conduit/Services/AppState+Dashboards.swift` | One line at the end of each sign-out tells the Watch (`QuietWatchSignOuts`) |
| `Conduit/Views/Components/MarkdownText.swift` | Words in an unnamed fence wrap, each line on its own side, and an unnamed fence is colored as nothing (`QuietCodeLook`) |
| `Conduit/Views/Components/ReadableContentWidth.swift` | On a Mac the chat keeps one width and one text size, beside a sidebar or not |
| `Conduit/Views/Components/MarkdownText.swift`, `MarkdownProseRun.swift` | List markers in the text's color; bullets written flush under a numbered item stand inside it (`QuietFlushSubList`); a table's links as the rest; each marker carries its depth; four parser helpers lose `private` |
| `Conduit/Views/Components/SelectableTextView.swift`, `SelectableTextCanvas.swift` | Links in the words' color over a dotted line (`QuietLinkStyle`); a nested marker under its parent's first letter (`QuietListIndent`); each paragraph on the side it reads from (`QuietTextSide`) |
| `Conduit/Views/Components/MarkdownSelectionCoordinator.swift` | A selection's place is asked of the text view, which keeps its layout (`QuietSelectionGeometry`); a Mac's ⌘C copies a selection that spans blocks (`QuietMacKeys`), from the field too when nothing is selected there (`ReturnKeyTextView.swift`) |
| `Conduit/Views/LiveVoiceCallJobs.swift`, `LiveVoiceStyleViews.swift`, `ChatSupportSheets.swift`, `VoiceChatCallTranscriptSheet.swift`, `ConnectionSetupView.swift`, `V2/V2ArtifactsViews.swift`, `V2/V2PagesViews.swift`, `Components/MarkupBlock.swift`, `HTMLPreviewBlock.swift`, `DesktopCardBlock.swift`, `ChatCards.swift`, `ChatBackgroundWorkDock.swift`, `AuthorityQueueRows.swift` | A sheet's Done is a plain X (`QuietDoneButton`); its buttons come once it is on screen (`QuietSheetToolbar`) |
| `Conduit/Services/TranscriptScroller.swift`, `Conduit/Views/ChatView.swift` | A chat shows once its rows stand still, but a new chat's first message at once, and only the chat that began the wait ends it (`QuietChatSettle`); what is new in it is reached in one move (`QuietFreshRows`); a chat left in this sitting comes back at the line it was left at (`QuietReadingPlaces`); the jump button counts rows out of sight, not the empty room under a sent message |
| `Conduit/Views/Components/MarkdownText.swift` | A streamed table's first line waits until it is a table (`QuietStreamedTable`); a column keeps its longest word whole, a wide table fades where it goes on, and its Copy button stands past its corner (`QuietTableWords`, `QuietTableEdge`, `QuietTableCopy`); code in a person's own message has the text's color |
| `Conduit/Views/ChatActivityRows.swift` | A folded turn's time leaves out hours between two turns, and counts a tool without a duration until the next step (`QuietWorkedTime`) |
| `Conduit/Views/ChatView.swift` | A picture Hermes didn't give is asked for again with a tap (`QuietPictureRetry`); a person's message that Hermes kept inside a job's report has its own bubble (`QuietHostNotes.pieces`); what a digest's report says after its list is a card (`quietDigest`) |
| `Conduit/Views/CronReportCard.swift` | A handoff's card without the rule written under it for the bot (`QuietBotNotes`); a job's name in words, and its folded report on the side it reads from (`QuietReportSide`) |
| `Conduit/Views/TranscriptView.swift` | A tap on a row's words puts the keyboard away, and one on a field, a button or a link in the row doesn't; the list takes the touch where a bar covers a row, so nothing is pressed there (`hitTest`; both `QuietRowTap`); on a Mac the transcript, holding the keys after a click, hands a typed key to the field |
| `Conduit/Views/Components/ComposerBar.swift` | On a Mac, + has Screenshot, by the system's own picker; the empty field of a chat beside the open one shows Send dimmed, not a lock, as Quiet has no mic there; unsent words put back in that field have the cursor after them |
| `Conduit/Services/AppState+StreamEvents.swift` | On a Mac, `QuietChatWaits` hears each event too: a question or an approval in a chat beside the open one, which the Mac's panels show, was dropped. The iPhone's Release build has none of it |
| `Conduit/Services/KeptComposerChat.swift` | Not `final`: the composer of the Mac's menu bar window is one with a draft of its own (`QuietPanelComposer`) |
| `Conduit/Services/AppState+KeptChatSend.swift` | Where a send to a chat beside the open one fails, `QuietLostSends` hears why, twice: the answer is "no" alike for a message refused and for one that may have gone. Mac and Debug builds. A bot's main chat beside the open one runs in that bot when nothing else says whose it is, as upstream's slash commands there already have it: a menu bar chat's cards, emails and answers name the right bot |
| `Conduit/Views/Components/ComposerDraftStore.swift` | The words of the Mac's panels (`isQuietPanel`) are kept here, and never shared with other devices |
| `Conduit/Services/AppState+ChatWindows.swift`, `AppState+ChatWindowRestore.swift` | The Mac's panels aren't counted among the chat windows, of which there can be three (`quietChatWindowCount`) |
| `Conduit/Views/Components/ComposerBar.swift`, `ComposerPasteTextView.swift` | Lines scrolled out of a full field fade at its edges, and a Mac's scroller inside it is gone; the cursor goes after words put in the field; a late connection error waits three seconds while a reconnect is under way |
| `Conduit/Services/SessionContentSearch.swift` | A hit says who wrote the message, so a search leaves out a subagent's chat and a job's prompt, and lists a chat that only a tool's output matched by its title alone (`QuietSearchTidy`) |

## State

| File | Change |
| --- | --- |
| `Conduit/Services/AppState.swift` | `quietJobsFailed`; the device's light or dark look until one is picked; a new chat takes the keyboard on a phone too |
| `Conduit/Services/AppState+SessionControl.swift` | A chat's goal is noted for the Goals page |
| `Conduit/Services/AppState+BotMode.swift` | The field says bot, not agent, while it checks |
| `Conduit/Services/AppState+Session.swift` | A list refresh that missed doesn't put an error over the open chat's field while the list is here |
| `Conduit/Views/Components/ComposerLayout.swift` | The Mac app counts as a Mac: its chats open ready to type, and the field keeps the keys after a send |
| `Conduit/Services/AppState+SlashCommands.swift` | The chat goes back only as an edited message is sent, never when Edit is tapped (`QuietMessageEditing`) |
| `Conduit/Services/AppState+Voice.swift`, `AppState+VoiceConversation.swift` | A tapped call's screen comes up before Hermes answers |
| `Conduit/Services/AppState+ScheduledJobs.swift` | A failed read of scheduled jobs shows in the activity sheet, not the composer |
| `Conduit/Services/AppState+SendMessage.swift` | A contact the message names is shared before it goes, where the host had no room for everyone; a send tells `QuietSendLanding` it began, and that it waits while that share is out. A Mac's Quit waits for a send under way, here and in `AppState+VoiceMessage.swift` (`QuietSendsUnderWay`) |
| `Conduit/Services/AppState+ResponseHaptics.swift`, `Haptics.swift` | Vibrates only as the reply's first words arrive: not for tools, thinking, errors or the end |
| `Conduit/Services/AppState+FarChatSettings.swift` | Work folds to one row; a message sent mid-reply steers |
| `Conduit/Services/HermesClient.swift`, `SilenceMarkers.swift` | No warning about an empty reply when the bot answered with a reaction (`QuietReactionReply`) |
| `Conduit/CarPlay/AppStateRuntimeRegistry.swift` | Sample chats for simulator checks, DEBUG builds only |
| `Conduit/Services/PushNotificationService.swift` | A tapped or shown notification knows it is Pulse's by its sealed words (`isPulse`) |
| `Conduit/Services/AppState+OpenChat.swift` | A bot's main chat opens from where Hermes last said it is, and Hermes is asked behind it (`QuietMainChatLookup`); Pulse's notifications open the Feed and a job's its answer in the activity, at the tap and again once Hermes is there (`QuietTapPlace`) |
| `Conduit/Services/AppState+AppIconBadge.swift` | The number counts only what Quiet shows as unread, and leaves out notifications seen in the Feed or the activity (`QuietNews`) |
| `Conduit/Services/AppState+Reconciliation.swift`, `ChatResumeCoordinator.swift` | A launch opens at the newest message, and on the bot's main chat, which stays the chat a launch comes back to, until it is gone from the host (`forgetSession`) |
| `Conduit/Views/ChatRowState.swift`, `Conduit/Services/AppState+BotMode.swift` | A turn cut off by the network is still working until Hermes says otherwise, and the field says it is being tried again (`QuietCutTurn`, `quietHermesWentQuiet`) |
| `Conduit/Services/AppState+VoiceConversation.swift` | A second tap on the call button leaves the first one's call alone, and a tap on another bot's calls that one in its place (`WaitingCall.profile`, in `AppState+Voice.swift`) |

## Shortcuts

Quiet's shell answers `settingsDismissRequest`, so a shortcut's chat isn't left under Settings or another page (`QuietShellDuties`).

| File | Change |
| --- | --- |
| `Conduit/Intents/*.swift` | "Bot" in place of "Profile" in what a shortcut asks for |
| `Conduit/Views/ScreenQuestionViews.swift` | Ask Hermes About Screen is put together by hand: the shared shortcut runs upstream's app |

## Sign-in

| File | Change |
| --- | --- |
| `Conduit/Views/Login/LoginFlowModel.swift` | Face ID or Touch ID for opening the app starts off; Settings turns it on |
| `Conduit/Views/Login/LoginScreens.swift` | No Scan Code on a Mac; no Join as guest; "Require", not "Use", Face ID or Touch ID |

## Mac

Upstream's sources build for the Mac almost as they are. What Catalyst lacks has a stand-in of the same name in
`Conduit/Quiet/Mac/QuietMacStandIns.swift` and `QuietMacNoActivities.swift`, which the module takes before the system's.
After a merge, a new "unavailable in Mac Catalyst" error wants one more there. `ProcessInfo.isiOSAppOnMac` is one of them:
it answers yes, so upstream's own rules for a Mac hold.

| File | Change |
| --- | --- |
| `Conduit/ConduitApp.swift` | The Mac's menus in place of upstream's shortcuts, its first window size, and the Settings and browser windows; the app delegate is a `UIResponder`, to take the document commands out of File |
| `Conduit/Phone/PhoneAlarmSource.swift` | AlarmKit is left out on a Mac |
| `ConduitWidgets/LauncherWidgets.swift` | `QuietTurnActivity` is left out on a Mac, which has no Live Activities |
| `Shared/NotificationE2E.swift`, `Shared/Location/LocationSharedStore.swift`, `Shared/Widgets/PulseWidgetFeed.swift` | The keychain group a Mac's extensions share with the app |
| `Conduit/Views/Components/ImageGalleryViewer.swift` | A Mac's picture stands under the viewer's bar, not behind it |
| `Conduit/Strings/*.xcstrings`, `Conduit/Localizable.xcstrings` | Not edited. 57 of their strings that name the iPhone have a Mac's wording in `Config/Mac/QuietMac.xcstrings`, put over them in the built Mac app by `scripts/quiet-mac-wording.py`. A key upstream renames fails `scripts/tests/test_quiet_mac_wording.py` |

## Lock Screen

| File | Change |
| --- | --- |
| `Conduit/Services/LiveTurnActivities.swift` | A turn waits in `QuietLongTurns` until it proves long; one seen to its end in the app leaves at once; messages from the computer show none unless asked; a card is up, and its push address sent, before the app is suspended; every dashboard bot's ended turn settles its card; a card taken down by a look at the app goes up again as it is left, and Hermes is asked about it |
| `ConduitWidgets/LauncherWidgets.swift` | The bundle holds Quiet's widgets and Live Activity in place of upstream's, and Quiet's Lock Screen widgets and controls (`QuietQuickWidgets`: a call, a voice message and a chat, each with a bot to pick, and Open Conduit); of upstream's controls New Chat stays, and Quiet's Call and Voice Message stand in for Talk and Voice Message |
| `Conduit/Views/AuxiliaryViews.swift` | The same default on that switch |

## Widgets, Watch and CarPlay

| File | Change |
| --- | --- |
| `Conduit/Services/AppState+Widgets.swift`, `ProfileAppearanceStore.swift` | Quiet's widgets reload with upstream's |
| `Shared/WatchVoice/WatchCallVoices.swift`, `Conduit/Services/AppState+HermesCalls.swift` | The phone tells the Watch whether Quiet is on, and of a sign-out (`quietSignedOut`, `quietSignOuts`); once signed out the dashboard and the bots are left out, which an older Watch app goes by (`quietToldToAnyWatch`) |
| `Conduit/Watch/WatchVoiceLink.swift`, `ConduitWatch/WatchLink.swift` | Carry Quiet's own messages: chats, faces, words and recordings |
| `Conduit/Watch/WatchSettingsSection.swift`, `Conduit/Views/HandsFreeProfileSettingsSection.swift` | The iPhone's Apple Watch settings describe Quiet's Watch app, its faces and chats, while Quiet is on (`QuietWatchWords`) |
| `ConduitWatch/ConduitWatchApp.swift`, `WatchCallView.swift`, `WatchTheme.swift` | `QuietWatchHome` and `QuietWatchCall`; blue on plain black; no mode's name as a title |
| `ConduitWatch/ConduitWatchApp.swift`, `ConduitWatch/Widgets/ConduitWatchWidgets.swift` | Quiet's complications (`ConduitWatch/Widgets/Quiet/`): a voice message to the main bot, its chat and the app itself, each a link the app opens (`QuietWatchRoute`, `QuietWatchRouter`) |
| `Conduit/Services/AppState+WatchCalls.swift`, `Conduit/Watch/WatchDirectBroker.swift`, `ConduitWatch/WatchBridgeCallModel.swift`, `ConduitWatch/WatchDirectCallModel.swift` | While a Watch call runs, its chats are held as on screen at Hermes, so their replies aren't sent to the wrist as notifications too (`QuietWatchCallHold`): the bot's own chat, and the chat of each job the call starts, which the Watch names to the iPhone as the job starts (`QuietWatchCallChats`) |
| `ConduitWatch/WatchVoiceCall.swift` | Opening the Watch app no longer starts a call by itself |
| `Conduit/CarPlay/CarPlayBrowseTemplates.swift`, `CarPlayVoiceCoordinator.swift`, `CarPlayVoiceArtwork.swift` | Two tabs, faces that call on a tap, and a plain ring around the face in a call (`QuietCar.swift`) |

CarPlay needs Apple's `carplay-voice-based-conversation` entitlement, which a personal team can't have:
`Config/Entitlements` leaves it out, so a build signed that way doesn't show in a car.

## Contacts

Everyone in Contacts can be shared, not only people picked one by one, so two texts had to stay true.

| File | Change |
| --- | --- |
| `Conduit/Info.plist`, `Conduit/InfoPlist.xcstrings` | "the people you share with Hermes" in place of "only the people you pick", in all 14 languages |
| `Conduit/Views/PhoneSettingsViews.swift` | The consent sheet says so too, and its buttons no longer cover the words |

## Bots

| File | Change |
| --- | --- |
| `Conduit/Info.plist`, `Conduit/InfoPlist.xcstrings` | "your bot" in place of "your agent" in the permission questions, in English |

## Identity

| File | Change |
| --- | --- |
| `Conduit/Models/AppIconChoice.swift` | The icon picker shows the mark in Quiet's blue |
| `Shared/NotificationE2E.swift`, `Shared/Notifications/NotificationAvatarFiles.swift`, `Shared/Widgets/PulseWidgetFeed.swift`, `Shared/Widgets/WidgetSnapshotStore.swift` | App Groups worked out from the bundle id |
| `ConduitWatch/Info.plist` | The companion's id from the build settings |

## Orange

`Conduit/Quiet/Components/QuietOrange.swift` declares `.orange` for the app target. It stands in front of
SwiftUI's, so upstream's warnings and waiting marks take Quiet's accent with no edit in each view, and stay
orange in the full UI. After a merge, a new palette that needs a real orange should use `Color(uiColor: .systemOrange)`.
`ConduitTests/Quiet/QuietOrangeInTests.swift` settles which `.orange` tests mean, so they compile unchanged.

## Tests

| File | Change |
| --- | --- |
| `ConduitTests/InterfaceOrientationTests.swift`, `SecurityBoundaryTests.swift` | Find the app by `Bundle.main`, not upstream's bundle id |
| `ConduitTests/WebKitNavigationPolicyConformanceTests.swift` | Lists Quiet's three web views, so their link rules are checked too |
| `ConduitTests/AppStateSessionCompressTests.swift`, `GPTLiveVoiceTests.swift`, `TranscriptScrollerTests.swift` | Quiet's edits, tapped calls and kept places, beside the helpers they need |
| `ConduitTests/VoiceMessageLockTests.swift` | Recording before the recognizer is ready, and sending a hands-free recording in one tap, beside the fakes they need |
| `ConduitTests/PhoneSyncTests.swift` | "Change without asking", beside the fakes it needs |
