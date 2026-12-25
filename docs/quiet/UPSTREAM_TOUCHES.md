# Upstream files Quiet changes

Everything else Quiet adds is in `Conduit/Quiet/`, `ConduitTests/Quiet/`, `Config/`, `docs/quiet/`,
`project.quiet.yml` and `Shared/DateOrder/QuietAppIdentity.swift`. Each edit below is marked `QUIET:` in the
source, and does nothing while `quiet.enabled` is off, except the identity ones, which follow the bundle id.

List them again after a merge:

    git grep -n 'QUIET' -- ':!Conduit/Quiet' ':!docs/quiet' ':!ConduitTests/Quiet'

## Shell

| File | Change |
| --- | --- |
| `Conduit/Views/RootView.swift` | `QuietRootView` in place of `V2Shell`; the older drawer shell's handlers stay off |
| `Conduit/ConduitApp.swift` | Quiet's accent instead of the saved one, which is never written |
| `Conduit/Theme.swift` | A flat backdrop, with nothing drifting |
| `Conduit/Views/AuxiliaryViews.swift` | Settings > Appearance: the switch back to Quiet, shown only in the full UI |
| `Conduit/Views/V2/V2VoiceButton.swift` | A plain button in toolbars, so the Duo's strip stacks it |

## Chat

| File | Change |
| --- | --- |
| `Conduit/Views/ChatView.swift` | Quiet's rows for agent, user, steering, system, streaming, approval and empty states; flat cards; text size and font; the docks above the composer that the activity sheet covers are hidden |
| `Conduit/Views/ChatActivityRows.swift` | The "Worked for" line without a card; three dots while working; row spacing |
| `Conduit/Views/TranscriptLayout.swift` | Row spacing read when used rather than once |
| `Conduit/Views/Components/ComposerBar.swift` | One glass row: attach, field, and mic, Send or Stop |
| `Conduit/Views/Components/ComposerPasteTextView.swift`, `ReturnKeyTextView.swift` | The caret's color |
| `Conduit/Views/Components/MarkdownText.swift` | List markers in the text's color |

## State

| File | Change |
| --- | --- |
| `Conduit/Services/AppState.swift` | `quietJobsFailed`; the device's light or dark look until one is picked |
| `Conduit/Services/AppState+ScheduledJobs.swift` | A failed read of scheduled jobs shows in the activity sheet, not the composer |
| `Conduit/Services/AppState+FarChatSettings.swift` | Work folds to one row; a message sent mid-reply steers |
| `Conduit/CarPlay/AppStateRuntimeRegistry.swift` | Sample chats for simulator checks, DEBUG builds only |

## Identity

| File | Change |
| --- | --- |
| `Shared/NotificationE2E.swift`, `Shared/Notifications/NotificationAvatarFiles.swift`, `Shared/Widgets/PulseWidgetFeed.swift`, `Shared/Widgets/WidgetSnapshotStore.swift` | App Groups worked out from the bundle id |
| `ConduitWatch/Info.plist` | The companion's id from the build settings |
