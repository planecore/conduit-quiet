import Foundation

/// What a search of the messages shows. Hermes searches everything a chat
/// holds: what a tool returned, a subagent's brief, a job's prompt. A result
/// list of those read as the bot's insides (`{"tools": {"mcp__…`, literal
/// `\n`, "Subagent: CONTEXT: #3"). What a person or the bot said stays, as
/// plain words.
///
/// Hermes answers with one message for each chat, the one that matches
/// best, and not with the others. So a match in a tool's output says nothing
/// about what was said in that chat: the chat is listed by its title alone.
enum QuietSearchTidy {
    struct Row: Identifiable, Equatable {
        let id: String
        let openID: String
        let title: String
        /// Nil where the match is the bot's insides.
        let snippet: SessionSearchSnippet?
    }

    /// `prompts` are the jobs' own, by the job's id.
    static func rows(_ rows: [SessionContentSearchRow], prompts: [String: String] = [:]) -> [Row] {
        rows.compactMap { row in
            guard let found = self.row(title: row.title, snippet: row.hit.snippet, role: row.hit.role,
                                       chatID: row.hit.lineageRootID ?? row.hit.sessionID, prompts: prompts)
            else { return nil }
            return Row(id: row.id, openID: row.openID, title: found.title, snippet: found.snippet)
        }
    }

    static func row(title: String, snippet: SessionSearchSnippet, role: String?, chatID: String, prompts: [String: String] = [:])
        -> (title: String, snippet: SessionSearchSnippet?)? {
        guard let title = self.title(title) else { return nil }
        let role = role?.lowercased() ?? ""
        // A tool's output and Hermes' own instructions.
        guard ["", "user", "assistant"].contains(role), !isMachineText(snippet.plainText) else { return (title, nil) }
        if role == "user", let job = QuietJobAnswer.jobID(run: chatID) {
            // A scheduled job's run opens with the job's prompt, which nobody
            // said there. What else is under the person's name is a reply, or
            // what Hermes put round the prompt: the title alone.
            return prompts[job].map { isPart(snippet, of: $0) } == true ? nil : (title, nil)
        }
        let tidy = words(snippet)
        return (title, tidy.plainText.contains(where: \.isLetter) ? tidy : nil)
    }

    private static func isPart(_ snippet: SessionSearchSnippet, of prompt: String) -> Bool {
        let found = snippet.plainText.trimmingCharacters(in: CharacterSet(charactersIn: "…").union(.whitespaces))
        return !found.isEmpty && SessionSearchSnippet.oneLine(prompt).contains(found)
    }

    /// Nil for a chat nobody opens; the main chat by its name here.
    static func title(_ raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.hasPrefix("Subagent:") { return nil }
        if title.hasPrefix("Bot Chat (") { return String(localized: "Main chat") }
        return title
    }

    /// A tool's arguments or result: JSON, or a tool's name.
    static func isMachineText(_ text: String) -> Bool {
        let body = text.drop { $0 == "…" || $0.isWhitespace }
        if body.hasPrefix("{") || body.hasPrefix("[{") || body.hasPrefix("}") { return true }
        if text.contains("mcp__") || text.contains("\"tool_") || text.contains("\"tools\"") { return true }
        // Two or more quoted keys: `"data": { "web": [ { "title":`.
        return text.components(separatedBy: "\":").count > 2
    }

    /// The snippet without Markdown's marks and without an escaped line break.
    static func words(_ snippet: SessionSearchSnippet) -> SessionSearchSnippet {
        SessionSearchSnippet(runs: snippet.runs.compactMap { run in
            let text = plain(run.text)
            return text.isEmpty ? nil : SessionSearchSnippet.Run(text: text, isMatch: run.isMatch)
        })
    }

    static func plain(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\\t", with: " ")
        for mark in ["**", "__", "```", "`", "~~"] { text = text.replacingOccurrences(of: mark, with: "") }
        // [words](address) reads as its words.
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // A heading's or a quote's mark at the start of what was a line.
        text = text.replacingOccurrences(of: #"(^|\s)(#{1,6}|>)\s"#, with: "$1", options: .regularExpression)
        return text.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
    }
}
