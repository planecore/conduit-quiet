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

    private func file(_ agent: String) -> URL {
        URL.cachesDirectory.appending(path: "face-" + (agent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") + ".jpg")
    }

    /// The large one, or the small one every agent comes with until then.
    func face(_ agent: WatchPhoneContext.WatchAgent) -> UIImage? {
        faces[agent.profile] ?? agent.picture.flatMap(UIImage.init(data:))
    }

    /// Asked for once a launch, so a changed picture arrives.
    func load(_ agent: String) {
        if faces[agent] == nil { faces[agent] = UIImage(contentsOfFile: file(agent).path) }
        guard !asked.contains(agent) else { return }
        asked.insert(agent)
        Task {
            guard let answer = await WatchLink.shared.ask(.face(agent: agent)) else {
                asked.remove(agent)
                return
            }
            guard let data = answer.face, let image = UIImage(data: data) else { return }
            faces[agent] = image
            try? data.write(to: file(agent), options: .atomic)
        }
    }
}

extension WatchLink {
    /// Nil when the iPhone didn't answer. A raised wrist takes a moment to
    /// find it again, and the iPhone may have to open Conduit and connect.
    func ask(_ request: QuietWatchWire.Request) async -> QuietWatchWire.Answer? {
        for _ in 0..<15 where !WCSession.default.isReachable { try? await Task.sleep(for: .milliseconds(200)) }
        guard WCSession.default.isReachable else { return nil }
        return await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<QuietWatchWire.Answer?, Never>? = continuation
            func finish(_ answer: QuietWatchWire.Answer?) {
                waiting?.resume(returning: answer)
                waiting = nil
            }
            sendQuiet(QuietWatchWire.encode(request)) { answer in
                finish(answer.flatMap { QuietWatchWire.decode(QuietWatchWire.Answer.self, from: $0) })
            }
            Task {
                try? await Task.sleep(for: .seconds(30))
                finish(nil)
            }
        }
    }

    /// The iPhone's shell: Quiet's, unless it says otherwise.
    var isQuiet: Bool { phoneContext?.quiet != false }
}

/// One agent's chat on the wrist.
@MainActor
final class QuietWatchChatModel: ObservableObject {
    let agent: String
    @Published private(set) var messages: [QuietWatchWire.Message] = []
    @Published private(set) var isWorking = false
    @Published private(set) var needsPhone = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var problem: String?
    /// Said here and not in the chat as Hermes has it yet.
    @Published private(set) var pending: QuietWatchWire.Message?
    @Published private(set) var isSending = false
    private var sending: String?
    private var lastSeen: String?
    /// The chat's newest of the person's own when something was sent.
    private var lastMine: String?

    init(agent: String) { self.agent = agent }

    /// Reads while the chat shows, often only while something goes on.
    func follow() async {
        while !Task.isCancelled {
            await read()
            let isBusy = isWorking || sending != nil || pending != nil
            try? await Task.sleep(for: .seconds(isBusy ? 2 : 12))
        }
    }

    private func read() async {
        let asked = sending
        guard let answer = await WatchLink.shared.ask(.chat(agent: agent, sending: asked)) else {
            if !Task.isCancelled { problem = String(localized: "Can't reach your iPhone.") }
            return
        }
        guard !Task.isCancelled else { return }
        if let state = answer.sending, asked == sending { settle(state) }
        if let messages = answer.messages {
            if self.messages != messages { self.messages = messages }
            if pending != nil, sending == nil, messages.last(where: \.isMine)?.id != lastMine { pending = nil }
            let last = messages.last
            if hasLoaded, let last, !last.isMine, !answer.isWorking, last.id != lastSeen { WKInterfaceDevice.current().play(.notification) }
            if !answer.isWorking { lastSeen = last?.id }
            hasLoaded = true
            if sending == nil, !failed { problem = nil }
        } else if let problem = answer.problem {
            self.problem = problem
        }
        isWorking = answer.isWorking
        needsPhone = answer.needsPhone
    }

    /// What was sent didn't arrive: said until the next try.
    private var failed = false

    private func settle(_ state: QuietWatchWire.Sending) {
        switch state {
        case .working: return
        case .sent(let heard):
            if let heard, let pending { self.pending = .init(id: pending.id, isMine: true, text: heard) }
            isWorking = true
        case .failed(let words): fail(words)
        }
        sending = nil
    }

    private func fail(_ words: String) {
        failed = true
        problem = words
        pending = nil
        sending = nil
        WKInterfaceDevice.current().play(.failure)
    }

    private func begin(_ shown: String) -> String {
        let id = UUID().uuidString
        failed = false
        problem = nil
        lastMine = messages.last(where: \.isMine)?.id
        pending = .init(id: id, isMine: true, text: shown)
        return id
    }

    func say(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await deliver(begin(text)) { [.say(agent: self.agent, id: $0, text: text)] }
    }

    func say(recording: Data) async {
        let parts = QuietWatchWire.parts(of: recording)
        await deliver(begin("")) { id in
            parts.enumerated().map { .voice(agent: self.agent, id: id, part: $0.offset, of: parts.count, data: $0.element) }
        }
    }

    private func deliver(_ id: String, _ requests: (String) -> [QuietWatchWire.Request]) async {
        isSending = true
        defer { isSending = false }
        for request in requests(id) {
            // Once more: the iPhone takes the same one twice as once.
            if await WatchLink.shared.ask(request) != nil { continue }
            guard await WatchLink.shared.ask(request) != nil else {
                return fail(String(localized: "Can't reach your iPhone. Nothing was sent."))
            }
        }
        sending = id
        await read()
    }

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
