import Foundation

/// Hermes' cards in the Feed: the chat's own (RichCard), for looking at.
///
/// The Feed has no chat behind an item, so a card here has no button for
/// Hermes and asks nothing. Nor does it show a file of the host's.
enum QuietFeedCards {
    /// The kinds that say something by themselves, by the part that holds
    /// what they show. Also what a card whose writer forgot its type is.
    private static let parts: [(kind: RichCard.Kind, part: String)] = [
        (.timeline, "timeline"), (.list, "list"), (.stats, "stats"), (.chart, "chart"), (.weather, "weather"),
        (.comparison, "options"), (.table, "table"), (.progress, "progress"), (.places, "places"), (.callout, "callout"),
        (.place, "places"), (.map, "places"),
    ]

    /// The card as it is kept, or nil for one the Feed doesn't show.
    static func kept(_ raw: [String: Any], under title: String, from link: URL? = nil) -> String? {
        let type = (raw["type"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased()
        let found = type.map { type in parts.first { $0.kind.rawValue == type } } ?? parts.first { raw[$0.part] != nil }
        guard let found else { return nil }
        var card = raw.filter { ["title", "source", "ranked", found.part].contains($0.key) }
        card["type"] = found.kind.rawValue
        if let words = card["title"] as? String, QuietFeedItem.repeats(title: title, body: words) { card["title"] = nil }
        // A forecast without one isn't drawn.
        if found.kind == .weather, card["source"] == nil, let link, let host = link.host() {
            card["source"] = ["name": host, "url": link.absoluteString]
        }
        card[found.part] = onOpenWeb(card[found.part] as Any)
        return RichCard.cards(raw: [card], allowFrames: false).first?.normalizedJSON
    }

    /// Without the pictures that aren't on the open web (`QuietPictures`):
    /// a card in the Feed loads its own as soon as it is scrolled to.
    private static func onOpenWeb(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(onOpenWeb) }
        guard var object = value as? [String: Any] else { return value }
        if let photo = object["photo"] {
            let address = (photo as? [String: Any])?["url"] as? String
            if address.flatMap(QuietPictures.address) == nil { object["photo"] = nil }
        }
        return object
    }

    /// Read once: the page makes its items anew each time it is drawn.
    static func card(_ kept: String) -> RichCard? {
        if let read = read.object(forKey: kept as NSString) { return read.card }
        guard let json = try? JSONSerialization.jsonObject(with: Data(kept.utf8)) as? [String: Any],
              let card = RichCard(normalized: json, id: 0) else { return nil }
        read.setObject(Read(card), forKey: kept as NSString)
        return card
    }

    private final class Read {
        let card: RichCard
        init(_ card: RichCard) { self.card = card }
    }
    private static let read: NSCache<NSString, Read> = {
        let cache = NSCache<NSString, Read>()
        cache.countLimit = 80
        return cache
    }()

    /// What a card shows in words, for where it can't be drawn: a line each.
    static func words(_ card: RichCard) -> String {
        func line(_ name: String?, _ rest: String?...) -> String {
            let rest = rest.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            guard let name, !name.isEmpty else { return rest }
            return rest.isEmpty ? name : "\(name): \(rest)"
        }
        func number(_ value: Double, _ unit: String? = nil) -> String {
            [value.formatted(.number.grouping(.never).precision(.fractionLength(0...2))), unit]
                .compactMap { $0 }.joined(separator: " ")
        }
        var lines = card.title.map { [$0] } ?? []
        lines += card.stats.map { line($0.label, $0.value, $0.change, $0.detail) }
        lines += card.list.map { line($0.title, $0.value, $0.detail) }
        lines += card.timeline.flatMap { day in
            day.stops.map { line([day.label, $0.time].compactMap { $0 }.joined(separator: ", "), $0.text, $0.place, $0.note) }
        }
        lines += card.options.map { option in
            line(option.name, ([option.summary] + option.facts.map { "\($0.label) \($0.value)" }).compactMap { $0 }
                .joined(separator: ", "))
        }
        lines += card.places.map { line($0.name, $0.address, $0.note) }
        lines += card.progress.map { line($0.label, "\(number($0.value)) / \(number($0.goal, $0.unit))") }
        if let table = card.table { lines += ([table.columns] + table.rows).map { $0.joined(separator: " | ") } }
        if let chart = card.chart {
            lines += chart.series.map { series in
                line(series.name, zip(chart.labels, series.values).map { "\($0) \(number($1, chart.unit))" }.joined(separator: ", "))
            }
        }
        if let weather = card.weather {
            lines += [line(weather.place, weather.now.map { number($0.temp, "°\(weather.unit)") }, weather.now?.text)]
            lines += weather.days.map { line($0.day, "\(number($0.low))–\(number($0.high, "°\(weather.unit)"))") }
        }
        if let callout = card.callout { lines.append(callout.text) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
