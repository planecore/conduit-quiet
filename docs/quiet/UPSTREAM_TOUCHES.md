# Upstream files Quiet changes

Everything else Quiet adds is in `Conduit/Quiet/`, `ConduitTests/Quiet/`, `Config/`, `docs/quiet/`,
`project.quiet.yml`, `scripts/quiet-sync-upstream.sh`, `Shared/DateOrder/QuietAppIdentity.swift` and the
`QuietAppIcon` sets in the two asset catalogs. Each edit below is marked `QUIET:` in the
source, and does nothing while `quiet.enabled` is off, except the identity ones, which follow the bundle id, and the two texts under Contacts.

List them again after a merge:

    git grep -n 'QUIET' -- ':!Conduit/Quiet' ':!docs/quiet' ':!ConduitTests/Quiet'

## Shell

| File | Change |
| --- | --- |
| `Conduit/Views/RootView.swift` | `QuietRootView` in place of `V2Shell`; the older drawer shell's handlers stay off; upstream's crash-report offer stays off |
| `Conduit/ConduitApp.swift` | Quiet's accent instead of the saved one, which is never written |
| `Conduit/Theme.swift` | A flat backdrop, with nothing drifting; `conduitAttention` and the fallback accent are Quiet's |
| `Conduit/Cards/RichChartView.swift`, `Conduit/Cards/RichInfoCardViews.swift` | A chart's palette and the heat scale name the system's orange (see below) |
| `Conduit/Views/AuxiliaryViews.swift` | Settings > Appearance: the switch back to Quiet, shown only in the full UI; named and palette oranges |
| `Conduit/Views/LiveVoiceCallSheet.swift` | Live calls draw `QuietCallScreen`; the transcript leaves out its own status row |
| `Conduit/Views/VoiceConversationSheet.swift` | Classic voice draws `QuietCallScreen` too |
| `Conduit/Views/HealthSettingsViews.swift` | "Allow all" above the kinds of data |
| `Conduit/Views/V2/V2VoiceButton.swift` | A plain button in toolbars, so the Duo's strip stacks it |

## Chat

| File | Change |
| --- | --- |
| `Conduit/Views/ChatView.swift` | Quiet's rows for agent, user, steering, system, streaming, approval and empty states; flat cards; text size and font; the docks above the composer that the activity sheet covers are hidden; a question with choices is a bubble with dashed buttons (`QuietQuestionMessage`); thinking, tools, reviews, delegated work and a model change are one small line each (`QuietSteps.swift`); a work's result is said by the agent |
| `Conduit/Views/Components/PredictiveRow.swift` | Suggested replies leave the composer's strip; Quiet draws them in the last bubble |
| `Conduit/Cards/RichBoardCardViews.swift` | A board's follow-ups are the same dashed buttons |
| `Conduit/Views/ChatActivityRows.swift` | The "Worked for" line without a card; three dots while working; row spacing; the browser card under a turn's steps; open steps without a card; the number of tools |
| `Conduit/Views/TranscriptLayout.swift` | Row spacing read when used rather than once |
| `Conduit/Views/Components/ComposerBar.swift` | One glass row: attach, field, and mic, Send or Stop |
| `Conduit/Views/Components/ComposerPasteTextView.swift`, `ReturnKeyTextView.swift` | The caret's color |
| `Conduit/Views/Components/MarkdownText.swift` | List markers in the text's color |

## State

| File | Change |
| --- | --- |
| `Conduit/Services/AppState.swift` | `quietJobsFailed`; the device's light or dark look until one is picked |
| `Conduit/Services/AppState+ScheduledJobs.swift` | A failed read of scheduled jobs shows in the activity sheet, not the composer |
| `Conduit/Services/AppState+SendMessage.swift` | A contact the message names is shared before it goes, where the host had no room for everyone |
| `Conduit/Services/AppState+ResponseHaptics.swift`, `Haptics.swift` | Vibrates only as the reply's first words arrive: not for tools, thinking, errors or the end |
| `Conduit/Services/AppState+FarChatSettings.swift` | Work folds to one row; a message sent mid-reply steers |
| `Conduit/CarPlay/AppStateRuntimeRegistry.swift` | Sample chats for simulator checks, DEBUG builds only |

## Sign-in

| File | Change |
| --- | --- |
| `Conduit/Views/Login/LoginFlowModel.swift` | Face ID or Touch ID for opening the app starts off; Settings turns it on |

## Lock Screen

| File | Change |
| --- | --- |
| `Conduit/Services/LiveTurnActivities.swift` | A turn waits in `QuietLongTurns` until it proves long; one seen to its end in the app leaves at once; messages from the computer show none unless asked |
| `Conduit/Views/AuxiliaryViews.swift` | The same default on that switch |

## Contacts

Everyone in Contacts can be shared, not only people picked one by one, so two texts had to stay true.

| File | Change |
| --- | --- |
| `Conduit/Info.plist`, `Conduit/InfoPlist.xcstrings` | "the people you share with Hermes" in place of "only the people you pick", in all 14 languages |
| `Conduit/Views/PhoneSettingsViews.swift` | The consent sheet says so too, and its buttons no longer cover the words |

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
