import UIKit
import WidgetKit

/// Writes what Quiet's widgets show, as the pages read it.
@MainActor
final class QuietWidgetPublisher {
    static let shared = QuietWidgetPublisher()

    private let folder: URL?
    private let reload: () -> Void
    private var isWaiting = false

    init(folder: URL? = QuietWidgetData.folder, reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        self.folder = folder
        self.reload = reload
    }

    /// What the file holds. Only the app writes it, so it is read once:
    /// read and decoded for every list, and again to compare before each
    /// write, that was four reads of the file every three seconds on the
    /// main thread while the app did anything.
    private var kept: QuietWidgetData?
    /// The dashboard whose lists the widgets show now (`show(agent:)`).
    private var shownScope: String?

    /// Another dashboard's lists go as it comes into use.
    func update(scope: String, _ change: (inout QuietWidgetData) -> Void) {
        let before = kept ?? QuietWidgetData.read(from: folder) ?? QuietWidgetData()
        var data = before.scope == scope ? before : QuietWidgetData(scope: scope)
        change(&data)
        guard data != before else {
            kept = before
            return
        }
        // Kept once it is written: one that failed is tried again, not
        // taken for what the file holds.
        guard (try? data.write(to: folder)) == true else {
            kept = nil
            return
        }
        kept = data
        reloadSoon()
    }

    /// A list gathered for a dashboard that isn't the one in use any more:
    /// written late, it wiped the new one's lists to put its own in.
    private func isShown(_ scope: String) -> Bool { shownScope == nil || shownScope == scope }

    private func reloadSoon() {
        guard !isWaiting else { return }
        // Several lists come at once as the app opens.
        isWaiting = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            isWaiting = false
            reload()
        }
    }

    func show(agent: QuietWidgetData.Agent, scope: String) {
        shownScope = scope
        update(scope: scope) { $0.agent = agent }
    }

    func show(goals: [QuietGoal], scope: String) {
        update(scope: scope) { $0.goals = Self.rows(goals) }
    }

    nonisolated static func rows(_ goals: [QuietGoal]) -> [QuietWidgetData.Goal] {
        goals.lazy.filter { !$0.isTicked }.prefix(QuietWidgetData.goalsLimit).map {
            .init(id: $0.id, title: $0.title, status: $0.status, done: $0.steps.filter(\.isDone).count, total: $0.steps.count)
        }
    }

    func show(feed items: [QuietFeedItem], scope: String) async {
        var rows: [QuietWidgetData.Item] = []
        for item in items.prefix(QuietWidgetData.feedLimit) {
            // Only the first is shown with one.
            var name: String?
            if rows.isEmpty, let picture = await QuietPictures.picture(image: item.image, page: item.page) {
                name = await keep(picture, as: "feed-" + Self.fileName(item.id))
            }
            let text = item.plainBody.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            rows.append(.init(id: item.id, title: item.title, text: String(text.prefix(280)), emoji: item.emoji, picture: name))
        }
        guard !Task.isCancelled, isShown(scope) else { return }
        update(scope: scope) { $0.feed = rows }
    }

    func show(spaces: [QuietSpace], scope: String) async {
        let covers = QuietAppCovers.shared
        var rows: [QuietWidgetData.Space] = []
        for space in spaces.prefix(QuietWidgetData.spacesLimit) {
            var row = QuietWidgetData.Space(id: space.id, name: space.name, emoji: space.emoji, symbol: space.symbol)
            if space.kind == .app, let url = space.url {
                for isDark in [false, true] {
                    guard let picture = await covers.loadPicture(url, isDark: isDark),
                          let name = await keep(picture, as: "space-\(Self.fileName(space.id))-\(isDark ? "dark" : "light")")
                    else { continue }
                    if isDark { row.darkCover = name } else { row.lightCover = name }
                }
            }
            rows.append(row)
        }
        guard !Task.isCancelled, isShown(scope) else { return }
        update(scope: scope) { $0.spaces = rows }
    }

    /// The faces the app draws, by profile. A picture of the agent's own
    /// comes before them.
    func show(faces: [String: UIImage], dashboardID: String, in root: URL? = QuietWidgetData.faces) {
        var changed = false
        for (profile, face) in faces {
            guard let url = NotificationAvatars.url(profile: profile, dashboardID: dashboardID, root: root),
                  let data = face.pngData(), (try? Data(contentsOf: url)) != data else { continue }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            changed = (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil || changed
        }
        if changed { reloadSoon() }
    }

    // MARK: Pictures

    /// Short, the same each time, and safe as a file's name.
    nonisolated static func fileName(_ id: String) -> String {
        String(id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }

    /// At most `most` pixels a side: iOS leaves a widget blank whose picture
    /// has many more pixels than the widget. (byPreparingThumbnail counts in
    /// points, three pixels each on an iPhone.)
    nonisolated static func small(_ picture: UIImage, most: CGFloat = 800) async -> UIImage? {
        let pixels = CGSize(width: picture.size.width * picture.scale, height: picture.size.height * picture.scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let scale = min(1, most / max(pixels.width, pixels.height))
        let size = CGSize(width: max(1, (pixels.width * scale).rounded()), height: max(1, (pixels.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in picture.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private func keep(_ picture: UIImage, as name: String) async -> String? {
        guard let folder else { return nil }
        let file = name + ".jpg"
        guard let data = await Self.small(picture)?.jpegData(compressionQuality: 0.8) else { return nil }
        return await Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appending(path: file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return file
            } catch { return nil }
        }.value
    }
}

/// A widget's tap, or a link to one of the person's apps, until the shell takes it.
@MainActor
final class QuietPlaceRequests: ObservableObject {
    static let shared = QuietPlaceRequests()
    @Published var link: QuietWidgetLink?
    @Published var space: QuietSpace?
    /// A job's answer to show; the bot's page takes it once it is up.
    @Published var answer: QuietJobAnswer?
    /// Each one has the Feed read again, open or not.
    @Published var feedVisits = 0
    /// A notification already followed, before Hermes was there.
    var shownEarly: ConduitNotificationTarget?

    func show(_ place: QuietTapPlace) {
        switch place {
        case .feed:
            feedVisits += 1
            link = .feed
        case .ideas: link = .ideas
        case .answer(let answer): self.answer = answer
        }
    }

    /// A control's press (`OpenQuietIntent`).
    func take(_ link: QuietWidgetLink) {
        guard QuietPreference.isOn else { return }
        self.link = link
    }

    /// Whether the address was one of Quiet's own.
    func take(_ url: URL) -> Bool {
        guard QuietPreference.isOn, let link = QuietWidgetLink(url: url) else { return false }
        self.link = link
        return true
    }
}
