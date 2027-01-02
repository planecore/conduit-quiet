import AVFoundation
import SwiftUI
import WatchConnectivity
import WatchKit

/// The agents' faces at the screen's size, kept on the Watch.
@MainActor
final class QuietWatchFaces: ObservableObject {
    static let shared = QuietWatchFaces()

    @Published private var faces: [String: UIImage] = [:]
    private var asked: Set<String> = []

    /// The iPhone is signed out: nobody's faces stay either.
    func forget() {
        (faces, asked) = ([:], [])
        let kept = (try? FileManager.default.contentsOfDirectory(at: .cachesDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in kept where file.lastPathComponent.hasPrefix("face-") { try? FileManager.default.removeItem(at: file) }
    }

    private func file(_ agent: String) -> URL {
        URL.cachesDirectory.appending(path: "face-" + (agent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") + ".jpg")
    }

    /// The large one, or the small one every agent comes with until then.
    func face(_ agent: WatchPhoneContext.WatchAgent) -> UIImage? {
        faces[agent.profile] ?? agent.picture.flatMap(UIImage.init(data:))
    }

    /// One kept this long is asked for again, so a changed picture arrives.
    /// Each launch asked for every bot's, which woke Conduit on the iPhone
    /// once for each.
    private static let keptFor: TimeInterval = 6 * 3600

    func load(_ agent: String) {
        if faces[agent] == nil { faces[agent] = UIImage(contentsOfFile: file(agent).path) }
        guard !asked.contains(agent) else { return }
        let taken = try? file(agent).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if faces[agent] != nil, let taken, Date().timeIntervalSince(taken) < Self.keptFor { return }
        asked.insert(agent)
        let account = WatchLink.shared.phoneContext?.quietAccount
        Task {
            guard let answer = await WatchLink.shared.ask(.face(agent: agent)) else {
                asked.remove(agent)
                return
            }
            guard !QuietWatchRules.isStale(askedOn: account, now: WatchLink.shared.phoneContext?.quietAccount) else { return }
            guard let data = answer.face, let image = UIImage(data: data) else { return }
            faces[agent] = image
            try? data.write(to: file(agent), options: .atomic)
        }
    }
}

extension WatchLink {
    /// Nil when the iPhone didn't answer.
    func ask(_ request: QuietWatchWire.Request) async -> QuietWatchWire.Answer? { await reply(to: request).answer }

    /// A raised wrist takes a moment to find the iPhone again, and the iPhone
    /// may have to open Conduit and connect.
    func reply(to request: QuietWatchWire.Request) async -> QuietWatchReply {
        for _ in 0..<15 where !WCSession.default.isReachable { try? await Task.sleep(for: .milliseconds(200)) }
        guard WCSession.default.isReachable else { return .outOfReach }
        return await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<QuietWatchReply, Never>? = continuation
            var limit: Task<Void, Never>?
            func finish(_ answer: QuietWatchWire.Answer?) {
                waiting?.resume(returning: answer.map(QuietWatchReply.answer) ?? .lost)
                waiting = nil
                // Each answered ask left a half-minute sleep behind it.
                limit?.cancel()
            }
            sendQuiet(QuietWatchWire.encode(request)) { answer in
                finish(answer.flatMap { QuietWatchWire.decode(QuietWatchWire.Answer.self, from: $0) })
            }
            limit = Task {
                guard (try? await Task.sleep(for: .seconds(30))) != nil else { return }
                finish(nil)
            }
        }
    }

    /// Conduit on the iPhone was never opened, or is signed out there.
    var needsPhone: Bool { phoneContext?.quietNeedsPhone ?? true }

    /// The iPhone's shell: Quiet's, unless it says otherwise.
    var isQuiet: Bool { phoneContext?.quiet != false }
}

/// One agent's chat on the wrist.
@MainActor
final class QuietWatchChatModel: ObservableObject {
    /// Empty until the iPhone has said who the bots are: its main bot.
    private(set) var agent: String
    @Published private(set) var messages: [QuietWatchWire.Message] = []
    @Published private(set) var isWorking = false
    @Published private(set) var needsPhone = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var problem: String?
    /// Said here and not in the chat as Hermes has it yet.
    @Published private(set) var outbox = QuietWatchOutbox() {
        didSet {
            if outbox.isUndecided {
                Self.undecided[place] = outbox
            } else if Self.undecided[place]?.message?.id == oldValue.message?.id {
                Self.undecided[place] = nil
            }
        }
    }
    /// Kept past a chat that is closed: said again in the chat opened anew,
    /// the message is still that one.
    private static var undecided: [String: QuietWatchOutbox] = [:]
    private var place: String { "\(account ?? "")|\(agent)" }
    @Published private(set) var isSending = false
    /// The iPhone has taken a while to answer: the wait says what it is for.
    @Published private(set) var isSlow = false
    private var rules = QuietWatchRules()
    /// Counts the reads asked, so an answer that comes after a later one's
    /// isn't shown over it: the poll and the read after a send can both be out.
    private var asks = 0
    private var shown = 0
    private var slowNote: Task<Void, Never>?

    private let keep = QuietWatchKeep()
    private var account: String? { WatchLink.shared.phoneContext?.quietAccount }

    init(agent: String) {
        self.agent = agent
        messages = kept
        if let left = Self.undecided[place], left.mayHaveGone { outbox = left }
    }

    private var kept: [QuietWatchWire.Message] { account.map { keep.messages(of: agent, on: $0) } ?? [] }

    /// The iPhone has said who the bots are, and this chat is that one's:
    /// what was said in it so far, and a recording under way, go with it.
    func move(to bot: String) {
        guard bot != agent else { return }
        name(bot)
        messages = kept
        (hasLoaded, isWorking, needsPhone) = (false, false, false)
        rules = .init()
        Task { await read() }
    }

    private func name(_ bot: String) {
        let left = outbox
        outbox = .init()
        agent = bot
        outbox = left
    }

    /// The iPhone has someone else signed in, or nobody: the words on
    /// screen were the last one's.
    func accountChanged(from before: String?) {
        if before != nil { (messages, hasLoaded) = ([], false) }
        if !hasLoaded, messages.isEmpty { messages = kept }
    }

    /// Reads while the chat shows, often only while something goes on.
    func follow() async {
        while !Task.isCancelled {
            await read()
            let isBusy = isWorking || outbox.pending != nil
            try? await Task.sleep(for: .seconds(isBusy ? 2 : 12))
        }
    }

    /// Says so after a few seconds of a wait, and no longer once it is over.
    private func waiting<Result>(_ work: () async -> Result) async -> Result {
        slowNote?.cancel()
        slowNote = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            self?.isSlow = true
        }
        defer {
            slowNote?.cancel()
            if isSlow { isSlow = false }
        }
        return await work()
    }

    private func read() async {
        let asked = outbox.asked
        let (bot, askedOn) = (agent, account)
        asks += 1
        let ask = asks
        let reply = hasLoaded ? await WatchLink.shared.ask(.chat(agent: bot, sending: asked))
            : await waiting { await WatchLink.shared.ask(.chat(agent: bot, sending: asked)) }
        guard let answer = reply else {
            if !Task.isCancelled, ask > shown { problem = String(localized: "Can't reach your iPhone.") }
            return
        }
        // One asked before a newer one that has already answered: old news.
        guard !Task.isCancelled, ask > shown else { return }
        // Another bot's, or of an account that has been signed out since.
        guard bot == agent || answer.agent == agent,
              !QuietWatchRules.isStale(askedOn: askedOn, now: account) else { return }
        shown = ask
        // The main bot has a name now: the next message goes to it by that.
        if agent.isEmpty, let named = answer.agent, !named.isEmpty { name(named) }
        var failure: String?
        if let state = answer.sending, let asked, asked == outbox.asked { failure = settle(state, answer) }
        if let messages = answer.messages {
            if self.messages != messages {
                self.messages = messages
                if let account { keep.keep(messages, of: agent, on: account) }
            }
            // "Not sent" stood beside the message in the chat.
            if outbox.read(messages) { (problem, failure) = (nil, nil) }
            // As the reply shows, not when Hermes counts the turn as over,
            // which came ten to twenty seconds after the words.
            if rules.taps(for: messages) { WKInterfaceDevice.current().play(.notification) }
            hasLoaded = true
            if !outbox.isTaken, outbox.unsent == nil { problem = nil }
        } else if let problem = answer.problem, outbox.unsent == nil {
            // A send's own words for why it failed stay over a poll's.
            self.problem = problem
        }
        isWorking = answer.isWorking
        needsPhone = answer.needsPhone
        // After the chat that came with it, which may hold the message.
        if let failure { fail(failure) }
    }

    /// The words for why it didn't go, if so.
    private func settle(_ state: QuietWatchWire.Sending, _ answer: QuietWatchWire.Answer) -> String? {
        outbox.settle(state, heard: answer.heard, mayHaveGone: answer.mayHaveGone == true)
        switch state {
        case .working: problem = nil
        case .sent: isWorking = true
        case .failed(let words): return words
        }
        return nil
    }

    /// Said until the next try.
    private func fail(_ words: String) {
        problem = words
        WKInterfaceDevice.current().play(.failure)
    }

    /// One at a time (`isBusySending`): there is one place for a message on
    /// its way, and a second would take the first one's.
    private func begin(_ shown: String) -> String {
        problem = nil
        return outbox.begin(shown, lastMine: messages.last(where: \.isMine)?.id, earlier: Self.undecided[place])
    }

    func say(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusySending else { return }
        await deliver(begin(text)) { [.say(agent: self.agent, id: $0, text: text)] }
    }

    func say(recording: Data) async {
        guard !isBusySending else { return }
        let parts = QuietWatchWire.parts(of: recording)
        await deliver(begin("")) { id in
            parts.enumerated().map { .voice(agent: self.agent, id: id, part: $0.offset, of: parts.count, data: $0.element) }
        }
    }

    private func deliver(_ id: String, _ requests: (String) -> [QuietWatchWire.Request]) async {
        isSending = true
        defer { isSending = false }
        let delivery: QuietWatchDelivery = await waiting {
            guard await isNamed() else { return .nothing }
            return await QuietWatchDelivery.deliver(requests(id), question: .chat(agent: agent, sending: id)) {
                await WatchLink.shared.reply(to: $0)
            }
        }
        outbox.ended(delivery)
        if case .answered(.failed(let words), _, _) = delivery { return fail(words) }
        if outbox.mayHaveGone { return fail(String(localized: "Your iPhone didn't answer.")) }
        if outbox.unsent != nil { return fail(String(localized: "Can't reach your iPhone. Nothing was sent.")) }
        await read()
    }

    /// Waits for the list of bots, or for the name that comes with the
    /// chat (`read`), as long as the iPhone may take to answer.
    private func isNamed() async -> Bool {
        for _ in 0..<60 {
            if QuietWatchRules.isNamed(agent, in: WatchLink.shared.phoneContext) { return true }
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return false }
        }
        return false
    }

    /// A message is on its way, or its answer is: Type and Talk wait.
    var isBusySending: Bool { isSending || outbox.isTaken }

    #if DEBUG
    func show(_ messages: [QuietWatchWire.Message]) {
        self.messages = messages
        hasLoaded = true
    }
    #endif
}

/// Records a message on the Watch.
@MainActor
final class QuietWatchRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var levels = [CGFloat](repeating: 0.08, count: QuietWatchRecorder.bars)
    static let bars = 22

    private var recorder: AVAudioRecorder?
    private var meter: Task<Void, Never>?
    private let file = FileManager.default.temporaryDirectory.appending(path: "message.m4a")

    /// Nil once it records, else why it can't.
    func start() async -> String? {
        guard await WatchAudio.requestPermission() else { return WatchAudioError.permissionDenied.errorDescription }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 24_000,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: QuietWatchWire.longestRecording) else { throw WatchAudioError.noMicrophoneFormat }
            self.recorder = recorder
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return WatchAudioError.noMicrophoneFormat.errorDescription
        }
        isRecording = true
        WKInterfaceDevice.current().play(.start)
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard let self, let recorder = self.recorder else { return }
                recorder.updateMeters()
                let level = CGFloat(max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 45)))
                self.levels = self.levels.dropFirst() + [max(0.08, level)]
            }
        }
        return nil
    }

    /// The recording, unless it is let go of or holds nothing.
    func stop(keeps: Bool) -> Data? {
        // Nothing of its own to end. The chat asks this as it leaves the
        // screen, which it does for a call too: ending the audio session
        // then took the microphone from the call that had just started,
        // for the nine to twenty-five seconds the call took to notice.
        guard let recorder else { return nil }
        let length = recorder.currentTime
        // Its own time limit may have ended it: then the file is whole.
        let isWhole = !recorder.isRecording
        recorder.stop()
        self.recorder = nil
        meter?.cancel()
        isRecording = false
        levels = levels.map { _ in 0.08 }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: file) }
        guard keeps, isWhole || length > 0.5 else { return nil }
        return try? Data(contentsOf: file)
    }
}

/// A job a call started runs in a chat of its own at Hermes, whose reply
/// Hermes would send as a notification: to the iPhone, and so to this wrist,
/// in the middle of the call that asked for it. The Watch learns the chat as
/// the job starts and tells the iPhone, which holds it as on screen
/// (`QuietWatchCallHold`). Hermes names the chat only to the Watch until the
/// call ends.
enum QuietWatchCallChats {
    @MainActor static func tell(_ session: String?) {
        guard let session, !session.isEmpty else { return }
        Task { _ = await WatchLink.shared.ask(.callChat(sessions: [session])) }
    }
}
