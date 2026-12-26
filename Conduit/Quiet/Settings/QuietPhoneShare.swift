import Foundation

/// One thing from this iPhone the agent may use, as one switch over
/// upstream's own preferences.
enum QuietPhoneShare: String, CaseIterable, Identifiable {
    case calendar, reminders, focus, status, alarms, contacts, photos, shortcuts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calendar: String(localized: "Calendar")
        case .reminders: String(localized: "Reminders")
        case .focus: String(localized: "Focus")
        case .status: String(localized: "Battery and motion")
        case .alarms: String(localized: "Alarms and timers")
        case .contacts: String(localized: "Contacts")
        case .photos: String(localized: "Photos")
        case .shortcuts: String(localized: "Shortcuts")
        }
    }

    /// What isn't clear from the name.
    var detail: String? {
        switch self {
        case .photos: String(localized: "Asks before each photo")
        case .shortcuts: String(localized: "Only the ones you add")
        case .calendar, .reminders, .focus, .status, .alarms, .contacts: nil
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .focus: "moon"
        case .status: "battery.75percent"
        case .alarms: "alarm"
        case .contacts: "person.crop.circle"
        case .photos: "photo"
        case .shortcuts: "square.2.layers.3d"
        }
    }

    /// What the host has to serve for it.
    @MainActor var capability: String {
        switch self {
        case .calendar, .reminders, .focus, .status: AppState.phoneSyncCapability
        case .alarms: AppState.phoneAlarmsCapability
        case .contacts: AppState.phoneContactsCapability
        case .photos: AppState.phonePhotosCapability
        case .shortcuts: AppState.phoneShortcutsCapability
        }
    }

    /// Always listed; the others only once the host serves them.
    /// A Mac has this to share.
    var isOnMac: Bool {
        switch self {
        case .calendar, .reminders, .contacts, .photos, .shortcuts: true
        case .focus, .status, .alarms: false
        }
    }

    @MainActor var isBasic: Bool { capability == AppState.phoneSyncCapability }

    func isOn(in choices: PhoneSyncPreferences) -> Bool {
        switch self {
        case .calendar: choices.calendar != .off
        case .reminders: choices.reminders
        case .focus: choices.focus
        case .status: choices.status
        case .alarms: choices.alarms
        case .contacts: choices.contacts
        case .photos: choices.photos
        case .shortcuts: choices.shortcuts
        }
    }

    /// `choices` with only this one changed. A calendar keeps the level it
    /// was given, and starts at upstream's own.
    func set(_ on: Bool, in choices: PhoneSyncPreferences) -> PhoneSyncPreferences {
        var next = choices
        switch self {
        case .calendar: next.calendar = !on ? .off : choices.calendar == .off ? .full : choices.calendar
        case .reminders: next.reminders = on
        case .focus: next.focus = on
        case .status: next.status = on
        case .alarms: next.alarms = on
        case .contacts: next.contacts = on
        case .photos: next.photos = on
        case .shortcuts: next.shortcuts = on
        }
        return next
    }
}
