import SwiftUI

/// What a call says about itself, whichever engine carries it.
struct QuietCall {
    /// Whose profile answers.
    let profile: String
    let phase: LiveVoiceCallPhase
    let status: String
    /// What the person has to know: a limit reached, a failure.
    var note: String?
    /// Billed by the minute, which stays in sight.
    var billing: GPTLiveBilling?
    /// The last line said, and how VoiceOver says it.
    var caption: VoiceConversationTranscriptEntry?
    var captionLabel = ""
    /// The call goes on once its screen is closed.
    let isMinimisable: Bool
    let isSilenced: Bool
    let canSilence: Bool
    /// Stops the agent so the person can speak, while that is of use.
    var interrupt: (() -> Void)?
    let silence: () -> Void
    let close: () -> Void
    let end: () -> Void
    var retry: (() -> Void)?
    var modeSwitch: VoiceModeSwitch?
    /// Set for a live call: its chat, and asking before it sends.
    var jobs: VoiceBackgroundJobSupervisor?
    var openChat: ((ConduitAppLink) -> Void)?
    let showsCamera: Bool
}

/// A voice call: the agent's face, what it says, and three buttons. What is
/// wanted now and then is in one menu.
struct QuietCallScreen<Microphone: View, Waiting: View, Transcript: View>: View {
    let call: QuietCall
    let appState: AppState
    @Binding var showsTranscript: Bool
    @ViewBuilder let microphone: Microphone
    /// What Hermes asks, and what the call has it doing.
    @ViewBuilder let waiting: Waiting
    @ViewBuilder let transcript: Transcript

    @ObservedObject private var speaker = VoiceAudioSessionCoordinator.shared.nativeCallSpeaker
    @State private var showsDevices = false

    private var identity: ConversationAgentIdentity { appState.quietIdentity(of: call.profile) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if showsTranscript {
                transcript
            } else {
                // The face gives way first, then the page scrolls.
                ViewThatFits(in: .vertical) {
                    stage(face: 148)
                    stage(face: 104)
                    stage(face: 64)
                    ScrollView { stage(face: 64) }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxHeight: .infinity)
            }
            controls
        }
        .foregroundStyle(QuietTheme.textPrimary)
        .sheet(isPresented: $showsDevices) { QuietCallDevices() }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: call.close) {
                QuietCallBarGlyph(symbol: call.isMinimisable ? "chevron.down" : "xmark")
            }
            .accessibilityLabel(call.isMinimisable ? Text("Minimise call") : Text("Close"))
            Spacer(minLength: 0)
            if showsTranscript {
                Text(verbatim: call.status)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            if call.showsCamera {
                // Around the menu: the camera opens from what stays on screen.
                VoicePhotoButton(appState: appState) { open in menu(camera: open) }
            } else {
                menu(camera: nil)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, QuietTheme.pageMargin)
        .padding(.top, 18)
    }

    private func menu(camera: (() -> Void)?) -> some View {
        Menu {
            QuietMenuItems {
                if let camera { Button("Take a photo", systemImage: "camera", action: camera) }
                Button(call.isSilenced ? "Turn sound on" : "Turn sound off",
                       systemImage: call.isSilenced ? "speaker.wave.2" : "speaker.slash", action: call.silence)
                    .disabled(!call.canSilence)
                if let jobs = call.jobs, call.isMinimisable { QuietCallAsksFirst(jobs: jobs) }
                Section {
                    if let modeSwitch = call.modeSwitch { QuietCallModes(modeSwitch: modeSwitch) }
                    if VoiceAudioRouteNames.isAvailable {
                        Button("Microphone and speaker", systemImage: "airpods") { showsDevices = true }
                    }
                    if let jobs = call.jobs, let openChat = call.openChat { QuietCallChat(jobs: jobs, open: openChat) }
                }
            }
        } label: {
            QuietCallBarGlyph(symbol: "ellipsis")
        }
        .quietPlainMenu()
        .accessibilityLabel(Text("More"))
    }

    // MARK: Stage

    private func stage(face diameter: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            VStack(spacing: 0) {
                QuietCallFace(identity: identity, phase: call.phase, diameter: diameter)
                    .padding(.vertical, diameter * 0.24)
                Text(verbatim: identity.name)
                    .font(.title2.weight(.semibold))
                // The glow shows it speaks; what a tap does is worth more.
                (call.interrupt == nil ? Text(verbatim: call.status) : Text(QuietMac.isMac ? "Click to interrupt" : "Tap to interrupt"))
                    .font(.subheadline)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityLabel(Text(verbatim: call.status))
                    .padding(.top, 2)
            }
            .multilineTextAlignment(.center)
            .contentShape(Rectangle())
            .onTapGesture { call.interrupt?() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(call.interrupt == nil ? .isHeader : .isButton)
            .accessibilityHint(call.interrupt == nil ? Text(verbatim: "") : Text("Interrupts, so you can speak"))
            .accessibilityAction { call.interrupt?() }
            if let billing = call.billing { LiveVoiceBillingBadge(billing: billing).padding(.top, 8) }
            if let note = call.note {
                Text(verbatim: note)
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            Spacer(minLength: 16)
            caption
            Spacer(minLength: 16)
            waiting
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    /// One line at a time, whoever said it. Its room is kept, so the face
    /// stays put as lines come and go.
    private var caption: some View {
        Text(verbatim: call.caption?.text ?? "")
            .font(.title3)
            .foregroundStyle(call.caption?.speaker == .user ? QuietTheme.textSecondary : QuietTheme.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .top)
            .accessibilityLabel(Text(verbatim: call.captionLabel))
            .accessibilityHidden(call.caption == nil)
    }

    // MARK: Buttons

    private var controls: some View {
        HStack(spacing: 24) {
            if let retry = call.retry {
                QuietCallButton(title: Text("Try again"), symbol: "arrow.clockwise", action: retry)
            } else {
                microphone
                // Only in a call that came from Hermes, over the phone's own screen.
                if speaker.isShown {
                    QuietCallButton(title: Text("Speaker"), symbol: "speaker.wave.3.fill", isOn: speaker.isOn) {
                        _ = VoiceAudioSessionCoordinator.shared.setNativeCallSpeaker(!speaker.isOn)
                    }
                }
            }
            QuietCallButton(title: Text("Transcript"), symbol: "text.bubble", isOn: showsTranscript) { showsTranscript.toggle() }
            QuietCallButton(title: Text("End call"), symbol: "phone.down.fill", look: .ends, action: call.end)
        }
        .padding(.top, 16)
        .padding(.bottom, 24)
    }
}

// MARK: - Parts

/// The agent's face, with a glow that swells as it speaks and breathes while
/// it listens.
private struct QuietCallFace: View {
    let identity: ConversationAgentIdentity
    let phase: LiveVoiceCallPhase
    let diameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(LiveVoiceOrbPower.preferenceKey) private var motionEnabled = true
    @ObservedObject private var power = DevicePowerState.shared

    private var glow: Color? {
        switch phase {
        case .connecting, .listening, .speaking: QuietTheme.accent
        case .failed: QuietTheme.negative
        case .idle, .muted, .ending: nil
        }
    }

    var body: some View {
        let motion = LiveVoiceOrb.motion(for: phase)
        let moves = motion.amplitude > 0 && LiveVoiceOrbPower.animates(
            requested: true, enabled: motionEnabled, reduceMotion: reduceMotion, thermalState: power.thermalState
        )
        QuietAgentFace(identity: identity, diameter: diameter)
            .background {
                if let glow {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !moves)) { context in
                        let time = moves ? context.date.timeIntervalSinceReferenceDate : 0
                        let near = motion.amplitude * (0.7 * sin(time * motion.speed) + 0.3 * sin(time * motion.speed * 1.7 + 1))
                        let far = motion.amplitude * sin(time * motion.speed * 0.8 - 0.9)
                        ZStack {
                            Circle().fill(glow.opacity(0.10)).scaleEffect(1.34 + far * 1.6)
                            Circle().fill(glow.opacity(0.16)).scaleEffect(1.16 + near)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .opacity(phase == .ending ? 0.6 : 1)
            .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: phase)
            .accessibilityHidden(true)
    }
}

/// A round button without a caption; touch and hold shows its name.
struct QuietCallButton: View {
    enum Look { case plain, ends }

    let title: Text
    let symbol: String
    var isOn = false
    var look = Look.plain
    let action: () -> Void

    var body: some View {
        Button(action: action) { QuietCallButtonFace(title: title, symbol: symbol, isOn: isOn, look: look) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct QuietCallButtonFace: View {
    let title: Text
    let symbol: String
    var isOn = false
    var look = QuietCallButton.Look.plain

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let glyph = Image(systemName: symbol)
            .font(.system(size: 24, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 68, height: 68)
        Group {
            if look == .ends {
                glyph.foregroundStyle(.white).background(QuietTheme.negative, in: Circle())
            } else if isOn {
                glyph.foregroundStyle(QuietTheme.background).background(QuietTheme.textPrimary, in: Circle())
            } else {
                glyph.quietGlass(in: Circle(), interactive: isEnabled)
            }
        }
        .contentShape(Circle())
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityShowsLargeContentViewer { Label { title } icon: { Image(systemName: symbol) } }
    }
}

private struct QuietCallBarGlyph: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(QuietTheme.textPrimary)
            .frame(width: QuietTheme.controlDiameter, height: QuietTheme.controlDiameter)
            .quietGlass(in: Circle())
            .contentShape(Circle())
    }
}

/// The menu's rows that follow the call; each watches it alone, so its
/// progress doesn't redraw the screen.
private struct QuietCallAsksFirst: View {
    @ObservedObject var jobs: VoiceBackgroundJobSupervisor

    var body: some View {
        Toggle("Ask before sending", systemImage: "hand.raised", isOn: Binding(
            get: { jobs.asksBeforeSending }, set: { jobs.setAsksBeforeSending($0) }
        ))
    }
}

private struct QuietCallChat: View {
    @ObservedObject var jobs: VoiceBackgroundJobSupervisor
    let open: (ConduitAppLink) -> Void

    var body: some View {
        if let link = jobs.liveThread?.appLink { Button("Open the chat", systemImage: "message") { open(link) } }
    }
}

private struct QuietCallModes: View {
    let modeSwitch: VoiceModeSwitch

    var body: some View {
        Menu {
            QuietMenuItems {
                Picker("Voice", selection: Binding(
                    get: { modeSwitch.current }, set: { if modeSwitch.moves(to: $0) { modeSwitch.select($0) } }
                )) {
                    ForEach(VoiceModeChoice.allCases) { Text(verbatim: $0.title).tag($0) }
                }
            }
        } label: {
            Label("Voice", systemImage: "waveform")
            Text(verbatim: modeSwitch.current.title)
        }
    }
}

private struct QuietCallDevices: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VoiceCallAudioDeviceButtons()
                .padding(QuietTheme.pageMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .navigationTitle("Microphone and speaker")
                .navigationBarTitleDisplayMode(.inline)
                .quietSheetToolbar { ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } } }
        }
        .presentationDetents([.height(190), .medium])
    }
}
