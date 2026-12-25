import Foundation

/// What a turn did in the agent's browser, read from its steps as Hermes
/// reports them.
struct QuietBrowserWork: Equatable {
    enum State: Equatable { case working, done, failed }

    /// The first step's own id, the same live and in history.
    let id: String
    let state: State
    /// The page's title, or its site.
    let place: String?
    let page: URL?
    /// The last screenshot the agent took, a file on the Hermes host.
    let screenshot: String?

    static func isBrowser(_ toolName: String?) -> Bool {
        guard let name = toolName?.lowercased() else { return false }
        return name.hasPrefix("browser_")
    }

    /// Nil when none of `messages` used the browser.
    static func make(_ messages: [ChatMessage], isLive: Bool) -> QuietBrowserWork? {
        let calls = messages.compactMap { message in
            message.tool.flatMap { isBrowser($0.name) ? (message.id, $0) : nil }
        }
        guard let first = calls.first else { return nil }
        var page: URL?
        var title: String?
        var screenshot: String?
        var failed = false
        for (_, call) in calls {
            let input = object(call.input)
            let output = object(call.output)
            if let next = web(output?["url"]) ?? web(input?["url"]) {
                // A title names the page it came with, not the next one.
                if next != page { title = nil }
                page = next
            }
            if let next = words(output?["title"]) { title = next }
            if case .media(let paths)? = ToolResultPresentation.cached(
                toolName: call.name, input: call.input, output: call.output
            )?.body, let path = paths.last {
                screenshot = path
            }
            if call.status == .complete {
                failed = (output?["success"] as? Bool) == false || words(output?["error"]) != nil
            }
        }
        return QuietBrowserWork(
            id: first.1.id ?? first.0,
            state: isLive ? .working : failed ? .failed : .done,
            place: title ?? page.flatMap(site),
            page: page,
            screenshot: screenshot
        )
    }

    static func site(_ url: URL) -> String? {
        guard let host = url.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func object(_ text: String?) -> [String: Any]? {
        guard let text, text.utf8.count <= ToolResultPresentation.parseLimit else { return nil }
        let bare = ToolResultPresentation.unwrappingUntrustedBlocks(text)
        return (try? JSONSerialization.jsonObject(with: Data(bare.utf8))) as? [String: Any]
    }

    private static func words(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private static func web(_ value: Any?) -> URL? {
        guard let text = words(value), ToolResultPresentation.isWebURL(text) else { return nil }
        return URL(string: text)
    }
}
