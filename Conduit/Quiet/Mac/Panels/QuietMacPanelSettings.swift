#if targetEnvironment(macCatalyst)
import ServiceManagement
import SwiftUI

/// Quick Chat's shortcut, the menu bar's icon and opening with the Mac.
struct QuietMacPanelSettings: View {
    @ObservedObject private var panels = QuietMacPanels.shared
    @State private var login = QuietMacLogin.status
    @State private var loginProblem: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if !panels.isMissing {
            quickChat
            menuBar
        } else {
            loginSection
        }
    }

    private var quickChat: some View {
        Section {
            Toggle(isOn: Binding(get: { panels.hotKey != nil }, set: { on in
                panels.stopRecording()
                panels.set(on ? .last(in: .standard) : nil)
            })) {
                QuietSettingLabel(title: "Quick Chat from any app", symbol: "text.cursor")
            }
            if let key = panels.hotKey {
                LabeledContent {
                    HStack(spacing: 8) {
                        if key != .standard, !panels.isRecording {
                            Button("Reset") { panels.set(.standard) }
                                .accessibilityLabel(Text("Reset the shortcut"))
                        }
                        Button { panels.isRecording ? panels.stopRecording() : panels.record() } label: {
                            Group {
                                if panels.isRecording { Text("Type a shortcut") } else { Text(verbatim: panels.text(key)) }
                            }
                            .frame(minWidth: 110)
                        }
                        .accessibilityLabel(Text("Shortcut"))
                        .accessibilityValue(panels.isRecording ? Text("Type a shortcut") : Text(verbatim: panels.text(key)))
                        .accessibilityHint(Text("Press it, then the new shortcut"))
                    }
                    .buttonStyle(.bordered)
                } label: {
                    QuietSettingLabel(title: "Shortcut", symbol: "command")
                }
            }
        } footer: {
            footer
        }
        .onDisappear { if panels.isRecording { panels.stopRecording() } }
    }

    @ViewBuilder
    private var footer: some View {
        let key = panels.hotKey.map(panels.text) ?? ""
        switch panels.outcome {
        case .off: Text("The shortcut is off. The menu bar icon's own menu opens Quick Chat too.")
        case .on: Text("Press \(key) anywhere to ask your bot something. If another app answers to it too, choose a different shortcut.")
        case .takenBySystem:
            Text("\(key) doesn't work: macOS uses it, as Keyboard Shortcuts in System Settings shows. Choose a different shortcut.")
                .foregroundStyle(QuietTheme.negative)
        case .refused:
            Text("\(key) doesn't work: another app has it. Choose a different shortcut.").foregroundStyle(QuietTheme.negative)
        }
    }

    private var menuBar: some View {
        Section {
            Toggle(isOn: $panels.showsIcon) { QuietSettingLabel(title: "Show in menu bar", symbol: "menubar.rectangle") }
            loginToggle
        } footer: {
            loginFooter
        }
    }

    private var loginSection: some View { Section { loginToggle } footer: { loginFooter } }

    private var loginToggle: some View {
        Toggle(isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: { on in
            loginProblem = QuietMacLogin.set(on)
            login = QuietMacLogin.status
        })) {
            QuietSettingLabel(title: "Open at login", symbol: "power")
        }
        // System Settings has the same switch.
        .onChange(of: scenePhase) { login = QuietMacLogin.status }
    }

    @ViewBuilder
    private var loginFooter: some View {
        if let loginProblem {
            Text("Couldn't change that: \(loginProblem)").foregroundStyle(QuietTheme.negative)
        } else if login == .requiresApproval {
            Button("Allow it in System Settings") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.borderless)
        } else {
            Text("Your bot's chat, a click away, also with Conduit's window closed.")
        }
    }
}
#endif
