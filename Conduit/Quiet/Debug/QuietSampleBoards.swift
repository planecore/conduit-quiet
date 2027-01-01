#if DEBUG
import Foundation

/// Cards to look at with no Hermes: `-QUIET_UI_TEST_BOARDS ask` (or
/// `compare`, `answered`), or the path of a JSON file of cards, such as
/// ConduitTests/Fixtures/card-vectors.json. With
/// `-QUIET_UI_TEST_BOARDS_KIND stats` only the cards of that type.
@MainActor
enum QuietSampleBoards {
    static var name: String? { UserDefaults.standard.string(forKey: "QUIET_UI_TEST_BOARDS") }
    static var isOn: Bool { name != nil }

    private static let order: [String: Any] = [
        "type": "composed", "title": "Clay for the autumn bowls",
        "sections": [
            ["items": [["kind": "table", "table": [
                "columns": ["Item", "Qty", "Price"],
                "rows": [["Stoneware, buff", "4 bags", "£62.00"], ["Celadon glaze", "1 litre", "£16.50"], ["Delivery", "1", "£6.00"]],
            ] as [String: Any]]]],
            ["items": [["kind": "metric", "label": "Total", "value": "£84.50", "change": "VAT included"]]],
            ["items": [["kind": "field", "input": "choice", "label": "Deliver to", "id": "where", "options": ["Studio", "Home"], "value": "Studio"]]],
        ],
        "actions": [
            ["label": "Order it", "action": "tap", "id": "order", "style": "primary"],
            ["label": "Not now", "action": "send", "target": "Not now, keep the clay in the basket"],
        ],
    ]

    private static let checkIn: [String: Any] = [
        "type": "composed", "title": "How was the bisque firing?",
        "sections": [["items": [["kind": "text", "text": "It ended at 06:40, an hour later than planned."]]]],
        "actions": [
            ["label": "All fine", "action": "send", "target": "All fine with the bisque firing", "style": "primary"],
            ["label": "Some cracked", "action": "send", "target": "Some cracked in the bisque firing"],
            ["label": "Ask me tonight", "action": "send", "target": "Ask me tonight about the firing"],
        ],
    ]

    private static let comparison: [String: Any] = [
        "type": "comparison", "title": "Getting to Orkney with the van", "source": ["name": "The ferry companies"],
        "options": [
            [
                "name": "Scrabster to Stromness", "summary": "The shortest drive, and past the Old Man of Hoy.", "recommended": true,
                "facts": [["label": "Price", "value": "£128"], ["label": "Crossing", "value": "1 h 30 min"], ["label": "Leaves", "value": "13:15"]],
                "pros": ["Room for the kiln shelves", "A café on board"], "cons": ["Rough in an east wind"],
            ],
            [
                "name": "Gills Bay to St Margaret's Hope", "summary": "The cheapest.",
                "facts": [["label": "Price", "value": "£97"], ["label": "Crossing", "value": "1 h 5 min"], ["label": "Leaves", "value": "09:30"]],
                "pros": ["Three a day"], "cons": ["An early start"],
            ],
            [
                "name": "Aberdeen to Kirkwall", "facts": [["label": "Price", "value": "£214"], ["label": "Crossing", "value": "6 h"]],
                "pros": [], "cons": ["Gets in at 23:00"],
            ],
        ] as [[String: Any]],
    ]

    private static var given: [[String: Any]] {
        guard let name else { return [] }
        switch name {
        case "compare": return [comparison]
        case "ask", "answered": return [order, checkIn]
        default:
            guard let data = FileManager.default.contents(atPath: name), let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
            let cards = (json as? [String: Any]).map { ($0["cases"] as? [[String: Any]] ?? []).flatMap { $0["output"] as? [[String: Any]] ?? [] } }
                ?? json as? [[String: Any]] ?? []
            let kind = UserDefaults.standard.string(forKey: "QUIET_UI_TEST_BOARDS_KIND")
            return cards.filter { kind == nil || $0["type"] as? String == kind }
        }
    }

    static func row(_ id: String, _ card: [String: Any]) -> ChatMessage {
        let answer: [String: Any] = ["ok": true, "cards": [card]]
        let text = (try? JSONSerialization.data(withJSONObject: answer)).map { String(decoding: $0, as: UTF8.self) }
        return ChatMessage(id: id, role: .tool, content: "", timestamp: "", tool: ToolActivity(
            id: "\(id)-call", name: RichCard.toolName, input: "{}", output: text, status: .complete, duration: 1
        ))
    }

    static var rows: [ChatMessage] {
        var rows = given.enumerated().map { row("board-\($0.offset)", $0.element) }
        if name == "answered" {
            var allowed = ChatMessage(id: "board-allowed", role: .approval, content: "", timestamp: "")
            allowed.approval = ApprovalActivity(
                sessionId: "", requestId: "board-allowed", command: "rsync -a ~/studio/photos backup:/photos", description: "Copy the studio photos to the backup",
                choices: ["once", "deny"], allowPermanent: false, smartDenied: false, status: .approved, choice: "once"
            )
            rows.append(allowed)
            rows += ["Order it · Clay for the autumn bowls", "Some cracked in the bisque firing"].enumerated().map {
                ChatMessage(id: "board-answer-\($0.offset)", role: .user, content: $0.element, timestamp: "")
            }
        }
        return rows
    }
}
#endif
