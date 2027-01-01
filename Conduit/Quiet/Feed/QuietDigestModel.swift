import Foundation

/// One of the agent's lists on screen: what is kept shows at once, then what
/// Hermes has. Edits show at once and are saved one after the other over the
/// brief as Hermes holds it then, so two devices don't undo each other.
@MainActor
final class QuietDigestModel: ObservableObject {
    enum Phase: Equatable { case loading, ready, failed }

    let kind: QuietDigestKind
    @Published private(set) var runs: [QuietDigestRun] = []
    /// Nil while the list was never started.
    @Published private(set) var brief: QuietDigestBrief?
    @Published private(set) var phase = Phase.loading
    /// A run asked for here hasn't come back yet.
    @Published private(set) var isWriting = false
    @Published var saveFailed = false
    /// The list is kept, but Hermes wouldn't write it now.
    @Published var runFailed = false

    private var source: QuietDigestSource?
    private var scope: String?
    private var edits: [(inout QuietDigestBrief) -> Void] = []
    private var isSaving = false
    private var writing: Task<Void, Never>?

    /// How often, and how long, a run asked for here is looked for.
    var pollEvery: Duration = .seconds(8)
    var pollLimit = 45

    init(kind: QuietDigestKind) { self.kind = kind }

    /// `scope` names the profile and dashboard: another one's list goes.
    /// Counts the lists followed. A save compares it after each wait: the
    /// scope's name alone comes back the same after a switch away and back,
    /// with the edits it was saving gone.
    private var following = 0

    func follow(_ source: QuietDigestSource, scope: String) {
        guard self.scope != scope else { return }
        following += 1
        self.scope = scope
        self.source = source
        writing?.cancel()
        isWriting = false
        edits = []
        brief = nil
        phase = .loading
        runs = source.keptRuns(kind)
    }

    func load() async {
        guard let source, let scope else { return }
        do {
            let brief = try await source.brief(kind)
            let runs = brief == nil ? [] : try await source.runs(kind)
            guard scope == self.scope, !Task.isCancelled else { return }
            if edits.isEmpty, !isSaving { self.brief = brief }
            if self.runs != runs { self.runs = runs }
            phase = .ready
        } catch {
            guard scope == self.scope, !Task.isCancelled else { return }
            phase = .failed
        }
    }

    func change(_ edit: @escaping (inout QuietDigestBrief) -> Void) {
        var shown = brief ?? QuietDigestBrief()
        edit(&shown)
        brief = shown
        edits.append(edit)
        startSaving()
    }

    private func startSaving() {
        guard !isSaving, !edits.isEmpty else { return }
        isSaving = true
        Task {
            await saveEdits()
            isSaving = false
            // Edits made for another list while this one's save was out.
            startSaving()
        }
    }

    private func saveEdits() async {
        guard let source else { return }
        let list = following
        while !edits.isEmpty, list == following {
            let batch = edits
            do {
                var fresh = try await source.brief(kind) ?? QuietDigestBrief()
                guard list == following else { return }
                batch.forEach { $0(&fresh) }
                try await source.save(fresh, kind)
                guard list == following else { return }
                edits.removeFirst(min(batch.count, edits.count))
                if edits.isEmpty { brief = fresh }
            } catch {
                guard list == following else { return }
                edits = []
                saveFailed = true
                if let kept = try? await source.brief(kind), list == following { brief = kept }
                return
            }
        }
    }

    /// Keeps what was asked for, starting the list if need be, and has a new
    /// one written now. False when it couldn't be kept.
    func write(request: String?) async -> Bool {
        guard let source, let scope else { return false }
        do {
            var next = try await source.brief(kind) ?? QuietDigestBrief()
            if let request { next.request = request }
            try await source.save(next, kind)
            let before = Set(((try? await source.runs(kind)) ?? runs).map(\.id))
            guard scope == self.scope else { return true }
            brief = next
            phase = .ready
            isWriting = true
            writing?.cancel()
            // Hermes can hold its answer until the run is over, so the run is
            // looked for meanwhile, and only a refusal ends that.
            writing = Task { await waitForRun(besides: before) }
            Task { await askForRun(source, scope: scope) }
            return true
        } catch {
            return false
        }
    }

    private func askForRun(_ source: QuietDigestSource, scope: String) async {
        do {
            try await source.generate(kind)
        } catch {
            guard scope == self.scope, isWriting else { return }
            writing?.cancel()
            isWriting = false
            runFailed = true
        }
    }

    private func waitForRun(besides before: Set<String>) async {
        for _ in 0..<pollLimit {
            try? await Task.sleep(for: pollEvery)
            guard !Task.isCancelled else { return }
            await load()
            guard !Task.isCancelled else { return }
            if runs.contains(where: { !before.contains($0.id) }) { break }
        }
        isWriting = false
    }
}
