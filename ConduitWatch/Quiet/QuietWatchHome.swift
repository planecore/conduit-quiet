import SwiftUI
import WatchKit

/// The agents, a round face to a page. Opening one takes
/// its face down into the bar under its chat.
struct QuietWatchHome: View {
    @EnvironmentObject private var link: WatchLink
    /// Kept for the next launch: the Watch opened on the first bot each time.
    @AppStorage("quiet.watch.bot") private var selected = ""
    /// Kept outside the view: a call's screen takes this one's place, and
    /// when the call ended the Watch was on the first bot's face, where the
    /// next tap on Talk recorded for a bot nobody chose (`QuietWatchPlace`).
    @ObservedObject private var place = QuietWatchPlace.shared
    private var opened: WatchPhoneContext.WatchAgent? { place.opened }
    @State private var startsRecording = false
    @State private var showsSettings = false
    @ObservedObject private var router = QuietWatchRouter.shared

    static let blue = Color(red: 0.16, green: 0.42, blue: 0.95)

    private var agents: [WatchPhoneContext.WatchAgent] {
        #if DEBUG
        if let sample = QuietWatchSample.agents { return sample }
        #endif
        if let agents = link.phoneContext?.agents, !agents.isEmpty { return agents }
        let name = link.phoneContext.flatMap { context in
            context.activeDashboardID.flatMap { context.mainProfileNames?[$0] }
        }
        return [.init(profile: "", name: name ?? "Hermes")]
    }

    var body: some View {
        ZStack {
            TabView(selection: $selected) {
                ForEach(agents) { agent in
                    GeometryReader { proxy in
                        let face = QuietWatchFace.frame(in: proxy.size)
                        QuietWatchFace(agent: agent)
                            .frame(width: face.width, height: face.height)
                            .position(x: face.midX, y: face.midY)
                    }
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { open(agent) }
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: agent.name))
                        .accessibilityHint(Text("Opens the chat"))
                        .accessibilityAddTraits(.isButton)
                        .tag(agent.profile)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            // Under an open chat the faces aren't there to touch or to hear.
            .accessibilityHidden(opened != nil)
            if opened == nil {
                buttons
            }
            if let opened {
                QuietWatchChat(agent: opened, startsRecording: startsRecording) {
                    place.close()
                }
                .id(place.visit)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar {
            if opened == nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .sheet(isPresented: $showsSettings) { NavigationStack { WatchSettingsView() } }
        .onChange(of: agents.map(\.profile), initial: true) { _, profiles in
            // Not before the iPhone has said who the bots are: the one kept
            // from the last launch isn't in the list that stands in for it.
            guard link.phoneContext?.agents?.isEmpty == false || profiles.count > 1 else { return }
            if !profiles.contains(selected) || opened?.profile.isEmpty == true { selected = profiles.first ?? "" }
            place.meet(agents)
        }
        .onChange(of: router.asks, initial: true) { take() }
        .onChange(of: link.phoneContext != nil && needsPhone, initial: true) { _, isSignedOut in
            guard isSignedOut else { return }
            QuietWatchKeep().forget()
            QuietWatchFaces.shared.forget()
        }
        .onChange(of: link.phoneContext?.quietAccount, initial: true) { _, account in
            if let account { QuietWatchKeep().forget(allBut: account) }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-quietWatchChat") { open(shown) }
        }
        #endif
    }

    /// Opens what a complication asked for: the main bot's chat, recording at
    /// once for a voice message.
    private func take() {
        guard let route = router.take() else { return }
        showsSettings = false
        selected = agents[0].profile
        open(agents[0], recording: route == .voice)
    }

    /// Conduit on the iPhone was never opened, or is signed out there: the
    /// face alone said nothing of it.
    private var needsPhone: Bool {
        #if DEBUG
        if QuietWatchSample.agents != nil { return false }
        #endif
        return link.needsPhone
    }

    private var shown: WatchPhoneContext.WatchAgent { agents.first { $0.profile == selected } ?? agents[0] }

    private func open(_ agent: WatchPhoneContext.WatchAgent, recording: Bool = false) {
        startsRecording = recording
        place.open(agent)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(alignment: .center) {
                Button("Chat", systemImage: "message") { open(shown) }
                Spacer(minLength: 4)
                // A face alone doesn't tell two agents apart for everyone.
                if needsPhone {
                    Text("Open Conduit on iPhone")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                } else if agents.count > 1 {
                    // Two lines, and no larger than the room between the
                    // buttons allows: "Juniper" read "Juni…".
                    Text(verbatim: shown.name)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(shown.name.contains(" ") ? 2 : 1)
                        .minimumScaleFactor(0.6)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                Button("Talk", systemImage: "mic") { open(shown, recording: true) }
            }
            .buttonStyle(QuietWatchCircle())
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// On the smallest Watch the two buttons and the face between them touched.
enum QuietWatchSizes {
    private static let isSmall = WKInterfaceDevice.current().screenBounds.width < 170
    static let button: CGFloat = isSmall ? 40 : 44
    static let smallFace: CGFloat = isSmall ? 44 : 50
}

struct QuietWatchCircle: ButtonStyle {
    var fill = Color(white: 0.13)

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, fill: fill)
    }

    /// Dimmed while it can't be used: Type and Talk looked ready while a
    /// message was going out, and a tap did nothing.
    private struct Face: View {
        let configuration: Configuration
        let fill: Color
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: QuietWatchSizes.button, height: QuietWatchSizes.button)
                .background(fill, in: Circle())
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
        }
    }
}

/// Which chat is open, for as long as the app runs.
@MainActor
final class QuietWatchPlace: ObservableObject {
    static let shared = QuietWatchPlace()
    @Published private(set) var opened: WatchPhoneContext.WatchAgent?
    /// Counts the chats opened. One asked for again by a complication is
    /// opened anew, so a voice message starts recording again, and one that
    /// only learns whose it is stays the same, with what it records.
    private(set) var visit = 0

    func open(_ agent: WatchPhoneContext.WatchAgent) {
        visit += 1
        opened = agent
    }

    func close() { opened = nil }

    /// The iPhone has said who the bots are.
    func meet(_ agents: [WatchPhoneContext.WatchAgent]) {
        guard let opened else { return }
        let bot = QuietWatchRules.bot(ofChatWith: opened.profile, in: agents.map(\.profile))
        if bot != opened.profile { self.opened = agents.first { $0.profile == bot } }
    }
}

/// An agent's picture in a circle, or its letter on grey.
struct QuietWatchFace: View {
    let agent: WatchPhoneContext.WatchAgent
    @ObservedObject private var faces = QuietWatchFaces.shared

    /// Where it sits on a whole screen: clear of the edges, the clock and
    /// the buttons at the foot.
    static func frame(in screen: CGSize, foot: CGFloat = 60) -> CGRect {
        let top: CGFloat = 32
        let side = max(60, min(screen.width - 54, screen.height - top - foot))
        return CGRect(x: (screen.width - side) / 2, y: top + (screen.height - top - foot - side) / 2, width: side, height: side)
    }

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = faces.face(agent) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(verbatim: String(agent.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                        .font(.system(size: proxy.size.width * 0.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background(Color(white: 0.17))
            .clipShape(Circle())
        }
        .onChange(of: agent.profile, initial: true) { _, profile in faces.load(profile) }
    }
}

/// What a complication asked to open, kept until the faces are on screen to
/// open it: the link arrives at the app, which may still be starting or
/// showing a call.
@MainActor
final class QuietWatchRouter: ObservableObject {
    static let shared = QuietWatchRouter()

    /// Counts the asks, so the same place asked for twice opens twice.
    @Published private(set) var asks = 0
    private var asked: (route: QuietWatchRoute, at: Date)?
    /// An ask that waited longer than this (a call was on screen) is dropped:
    /// a recording that starts by itself a minute later is nobody's wish.
    static let waits: TimeInterval = 15

    /// False for a link that isn't one of Quiet's.
    func open(_ url: URL) -> Bool {
        guard let route = QuietWatchRoute(url: url) else { return false }
        // The app is open by now, which is all it asked.
        guard route != .open else { return true }
        asked = (route, Date())
        asks += 1
        return true
    }

    func take() -> QuietWatchRoute? {
        defer { asked = nil }
        guard let asked, Date().timeIntervalSince(asked.at) < Self.waits else { return nil }
        return asked.route
    }
}
