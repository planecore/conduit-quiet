import Foundation

/// A stand-in host on this Mac that fits the browser's page, for simulator
/// checks: it takes the plugin's own request, and its install.
@MainActor
enum QuietSampleSizer {
    static func sizer(_ base: URL) -> QuietBrowserSizer? {
        #if DEBUG
        guard base.host() == "127.0.0.1" else { return nil }
        let host = Host(base: base)
        return QuietBrowserSizer(chats: ["sample"], profile: "sample", requester: host, plugin: QuietBrowserPlugin { action, _ in
            try await host.requestJSON(path: "/plugins/\(action)", method: "POST", body: [:],
                                       timeoutMilliseconds: 5_000, maxResponseBytes: 0)
        })
        #else
        return nil
        #endif
    }

    #if DEBUG
    private final class Host: DashboardJSONRequester {
        let base: URL
        init(base: URL) { self.base = base }

        func requestJSON(path: String, method: String, body: [String: Any]?, timeoutMilliseconds: Int,
                         maxResponseBytes: Int) async throws -> [String: Any] {
            guard let url = URL(string: path, relativeTo: base) else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw DashboardTicketBridgeError.http(status: status, detail: "") }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
    }
    #endif
}
