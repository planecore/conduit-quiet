import SwiftUI
import WatchKit

/// An agent's chat: what was said, and at the foot the keyboard, the face
/// that leads back, and the microphone.
struct QuietWatchChat: View {
    let agent: WatchPhoneContext.WatchAgent
    let startsRecording: Bool
    let close: () -> Void

    @StateObject private var model: QuietWatchChatModel
    @StateObject private var recorder = QuietWatchRecorder()
    @EnvironmentObject private var call: WatchVoiceCall
    @EnvironmentObject private var link: WatchLink
    /// The face is as large as on the first screen, while this opens and closes.
    @State private var isFull = true
    @State private var recordingProblem: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    init(agent: WatchPhoneContext.WatchAgent, startsRecording: Bool, close: @escaping () -> Void) {
        self.agent = agent
        self.startsRecording = startsRecording
        self.close = close
        _model = StateObject(wrappedValue: QuietWatchChatModel(agent: agent.profile))
    }

    private static let barHeight: CGFloat = 52

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            transcript.opacity(isFull ? 0 : 1)
            // The words end above the buttons: they showed between and
            // behind them. Under the face, which stands among the buttons.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black, location: 0.4)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.barHeight + 26)
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .opacity(isFull ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            GeometryReader { proxy in
                // Scaled as one picture: resized, what it holds is laid out
                // anew and strays from the circle on the way.
                let face = QuietWatchFace.frame(in: proxy.size)
                QuietWatchFace(agent: agent)
                    .frame(width: face.width, height: face.height)
                    .contentShape(Circle())
                    .onTapGesture(perform: leave)
                    .scaleEffect(isFull ? 1 : QuietWatchSizes.smallFace / face.width)
                    .position(x: face.midX, y: isFull ? face.midY : proxy.size.height - 30)
                    .accessibilityElement()
                    .accessibilityLabel(Text("Back to \(agent.name)"))
                    .accessibilityAddTraits(.isButton)
            }
            .ignoresSafeArea()
            bar.opacity(isFull ? 0 : 1)
        }
        .toolbar {
            if !isFull, WatchVoiceCall.callsWork {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Call", systemImage: "phone") { call.start(agent: agent.profile.isEmpty ? nil : agent) }
                        .labelStyle(.iconOnly)
                        .disabled(recorder.isRecording)
                }
            }
        }
        .task {
            withAnimation(motion) { isFull = false }
            if startsRecording { await record() }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            #if DEBUG
            if let sample = QuietWatchSample.messages { return model.show(sample) }
            #endif
            await model.follow()
        }
        // The list of bots came while this was open, perhaps recording.
        .onChange(of: agent.profile) { _, bot in model.move(to: bot) }
        .onChange(of: link.phoneContext?.quietAccount) { before, _ in model.accountChanged(from: before) }
        .onDisappear { _ = recorder.stop(keeps: false) }
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.38) }

    private func leave() {
        guard !isFull else { return }
        _ = recorder.stop(keeps: false)
        guard let motion else { return close() }
        withAnimation(motion) { isFull = true } completion: { close() }
    }

    // MARK: Words

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 6) {
                    if !model.hasLoaded, model.messages.isEmpty, model.problem == nil, !recorder.isRecording {
                        ProgressView().padding(.top, 30)
                        // The iPhone may have to open Conduit and connect.
                        if model.isSlow { Text("Waiting for your iPhone…").quietWatchNote() }
                    } else if model.messages.isEmpty, model.outbox.message == nil, model.problem == nil, !recorder.isRecording {
                        Text("Say something to \(agent.name).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 30)
                    }
                    ForEach(model.messages) { bubble($0) }
                    if let pending = model.outbox.pending { bubble(pending).opacity(0.75) }
                    // What didn't go stays, so it isn't taken for sent.
                    if let unsent = model.outbox.unsent {
                        bubble(unsent).opacity(0.45)
                        if model.outbox.mayHaveGone {
                            Label("It may have gone", systemImage: "questionmark.circle").quietWatchNote()
                        } else {
                            Label("Not sent", systemImage: "exclamationmark.circle").quietWatchNote()
                        }
                    }
                    // The chat as last seen here, with the iPhone still to answer.
                    if !model.hasLoaded, !model.messages.isEmpty, model.problem == nil, !model.isSending, !recorder.isRecording {
                        if model.isSlow { Text("Waiting for your iPhone…").quietWatchNote() } else { ProgressView().padding(.vertical, 4) }
                    }
                    if model.isSending, model.isSlow, model.hasLoaded || !model.messages.isEmpty {
                        Text("Waiting for your iPhone…").quietWatchNote()
                    }
                    if recorder.isRecording { waves }
                    if model.isWorking, !recorder.isRecording {
                        Text("Working on it…").quietWatchNote()
                    }
                    if model.needsPhone {
                        Label("Needs you on your iPhone", systemImage: "iphone").quietWatchNote()
                    }
                    if let problem = recordingProblem ?? model.problem {
                        Text(verbatim: problem).quietWatchNote()
                    }
                    Color.clear.frame(height: Self.barHeight).id("end")
                }
                .padding(.horizontal, 4)
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .onChange(of: endKey, initial: true) {
                // Once what was added has its height: asked in the same
                // update, the scroll went to where the end had been, and
                // left the newest line behind the buttons.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    withAnimation(motion) { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
    }

    /// Everything that adds a line at the chat's end. An error, "Needs you
    /// on your iPhone" and a reply that grew weren't in it, so they came up
    /// behind the buttons and stayed there.
    private var endKey: EndKey {
        EndKey(last: model.messages.last, outbox: model.outbox, isRecording: recorder.isRecording,
               isWorking: model.isWorking, needsPhone: model.needsPhone, problem: recordingProblem ?? model.problem,
               isSlow: model.isSlow)
    }

    private struct EndKey: Equatable {
        let last: QuietWatchWire.Message?
        let outbox: QuietWatchOutbox
        let isRecording: Bool
        let isWorking: Bool
        let needsPhone: Bool
        let problem: String?
        let isSlow: Bool
    }

    private func bubble(_ message: QuietWatchWire.Message) -> some View {
        HStack(spacing: 0) {
            if message.isMine { Spacer(minLength: 24) }
            Group {
                // A recording before its words are back.
                if message.text.isEmpty { Image(systemName: "waveform") } else { Text(verbatim: message.text) }
            }
            .font(.body)
            .multilineTextAlignment(Self.isRightToLeft(message.text) ? .trailing : .leading)
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(message.isMine ? QuietWatchHome.blue : Color(white: 0.15), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !message.isMine { Spacer(minLength: 12) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message.isMine ? Text("You: \(message.text)") : Text("\(agent.name): \(message.text)"))
    }

    /// By the first letter that has a side of its own.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value)
        }
        return false
    }

    private var waves: some View {
        HStack(spacing: 2.5) {
            Spacer(minLength: 24)
            HStack(spacing: 2.5) {
                ForEach(Array(recorder.levels.enumerated()), id: \.offset) { _, level in
                    Capsule().fill(.white).frame(width: 2.5, height: 4 + 18 * level)
                }
            }
            .frame(height: 24)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(QuietWatchHome.blue, in: Capsule())
        }
        .animation(reduceMotion ? nil : .linear(duration: 0.09), value: recorder.levels)
        .accessibilityElement()
        .accessibilityLabel(Text("Recording"))
    }

    // MARK: Bar

    private var bar: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack {
                if recorder.isRecording {
                    Button("Cancel", systemImage: "xmark") { _ = recorder.stop(keeps: false) }
                } else {
                    TextFieldLink(prompt: Text("Message")) {
                        Label("Type", systemImage: "keyboard")
                    } onSubmit: { text in
                        Task { await model.say(text) }
                    }
                    .disabled(model.isBusySending)
                }
                Spacer(minLength: 0)
                if recorder.isRecording {
                    Button("Send", systemImage: "arrow.up") {
                        guard let sound = recorder.stop(keeps: true) else { return }
                        Task { await model.say(recording: sound) }
                    }
                } else {
                    Button("Talk", systemImage: "mic") { Task { await record() } }
                        .disabled(model.isBusySending)
                }
            }
            .buttonStyle(QuietWatchCircle())
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func record() async {
        recordingProblem = await recorder.start()
    }
}

private extension View {
    func quietWatchNote() -> some View {
        font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.vertical, 2)
    }
}

#if DEBUG
enum QuietWatchSample {
    static var agents: [WatchPhoneContext.WatchAgent]? {
        guard ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-quietWatch") }) else { return nil }
        return [.init(profile: "sample1", name: UserDefaults.standard.string(forKey: "quietWatchName") ?? "Juniper"), .init(profile: "sample2", name: "Atlas"), .init(profile: "sample3", name: "Penny")]
    }

    static var messages: [QuietWatchWire.Message]? {
        guard ProcessInfo.processInfo.arguments.contains("-quietWatchChat") else { return nil }
        return [
            .init(id: "1", isMine: true, text: "Anything I should know today?"),
            .init(id: "2", isMine: false, text: "Two things. The kiln is safe to open, and Theo bought more seafoam. I've asked him to explain himself."),
            .init(id: "3", isMine: true, text: "Remind me to check the bowls tomorrow"),
            .init(id: "4", isMine: false, text: "Done. Ten o'clock, once you've had your coffee."),
        ]
    }
}
#endif
