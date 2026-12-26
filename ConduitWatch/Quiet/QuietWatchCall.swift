import SwiftUI

/// The live call's first page: the agent in a ring, the words being
/// said over it, and at the foot are the microphone and End.
struct QuietWatchCall: View {
    @EnvironmentObject private var call: WatchVoiceCall
    @ObservedObject private var link = WatchLink.shared
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the page is saying, worked out by the page it stands in for.
    let status: String
    let hint: String?
    let caption: String?
    let mood: WatchLevelBars.Mood
    let canMute: Bool
    let canTap: Bool

    private var agent: WatchPhoneContext.WatchAgent {
        call.shownAgent ?? .init(profile: "", name: "Hermes")
    }

    private var words: String? { caption ?? hint }

    private var ring: Color {
        switch mood {
        case .attention: .watchAttention
        case .muted, .done: .gray
        case .working, .listening, .speaking: QuietWatchHome.blue
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { proxy in
                let face = QuietWatchFace.frame(in: proxy.size, foot: words == nil ? 60 : 134)
                Button { call.tap() } label: {
                    QuietWatchFace(agent: agent)
                        .opacity(isLuminanceReduced ? 0.4 : 1)
                        .padding(9)
                        .background(ringShape)
                }
                .buttonStyle(.plain)
                .disabled(!canTap)
                .accessibilityLabel(Text(verbatim: "\(agent.name), \(status)"))
                .frame(width: face.width, height: face.height)
                .position(x: face.midX, y: face.midY)
            }
            .ignoresSafeArea()
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: words == nil)
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                if let words {
                    Text(verbatim: WatchCallCaptions.newestWords(of: words, limit: 70))
                        .font(.footnote.weight(.medium))
                        .lineLimit(3)
                        .multilineTextAlignment(QuietWatchChat.isRightToLeft(words) ? .trailing : .leading)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color(white: 0.13).opacity(0.94), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityLabel(Text(verbatim: words))
                }
                buttons
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    /// Breathes while the call goes on, unless the Watch asks for calm.
    private var ringShape: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: isLuminanceReduced || reduceMotion)) { context in
            let isMoving = !isLuminanceReduced && !reduceMotion
            let speed = mood == .speaking ? 5.0 : 2.2
            let swell = isMoving ? 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * speed) : 0.5
            Circle()
                .strokeBorder(ring.opacity(0.65 + 0.35 * swell), lineWidth: 3 + 3 * swell)
        }
        .accessibilityHidden(true)
    }

    private var isMemoryOff: Bool { link.vetoed || link.memory?.off == true }

    private var buttons: some View {
        HStack(spacing: 4) {
            Button(call.isMuted ? "Unmute" : "Mute", systemImage: call.isMuted ? "mic.slash.fill" : "mic.fill") { call.toggleMute() }
                .buttonStyle(QuietWatchCircle(fill: call.isMuted ? .gray : Color(white: 0.13)))
                .disabled(!canMute)
            Spacer(minLength: 0)
            if call.phase != .onPhone, link.preparingMemory || link.memory != nil {
                Button(isMemoryOff ? "Memory off" : "Turn off memory for this call",
                       systemImage: isMemoryOff ? "checkmark.shield" : "brain") { link.turnOffMemory() }
                    .buttonStyle(QuietWatchCircle())
                    .disabled(isMemoryOff)
            } else {
                Text(verbatim: status)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Button("End call", systemImage: "phone.down.fill", role: .destructive) { call.end() }
                .buttonStyle(QuietWatchCircle(fill: .red))
                .disabled(call.phase == .ending)
        }
    }
}
