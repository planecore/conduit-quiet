#if DEBUG
import Foundation

/// A Hermes of made-up MCP servers, for the simulator and the tests. It
/// answers the calls the servers page makes, and remembers what they change.
@MainActor
final class QuietSampleServers: DashboardJSONRequester {
    struct Refused: LocalizedError { var errorDescription: String? { "Refused" } }

    /// Each agent's servers, as its config has them.
    var servers: [String: [String: [String: Any]]]
    var catalog: [[String: Any]] = []
    var keys: [String] = []
    /// Agents whose changes Hermes turns down.
    var refusing: Set<String> = []

    init(_ servers: [String: [String: [String: Any]]]) { self.servers = servers }

    func requestJSON(path: String, method: String, body: [String: Any]?, timeoutMilliseconds: Int,
                     maxResponseBytes: Int) async throws -> [String: Any] {
        let parts = URLComponents(string: path)
        let profile = parts?.queryItems?.first { $0.name == "profile" }?.value ?? body?["profile"] as? String ?? "default"
        let steps = (parts?.path ?? path).split(separator: "/").map(String.init)
        if method != "GET", !steps.contains("test"), refusing.contains(profile) { throw Refused() }
        switch (method, steps.dropFirst().joined(separator: "/")) {
        case ("GET", "mcp/servers"):
            return ["servers": (servers[profile] ?? [:]).map { name, entry -> [String: Any] in
                var row = entry.merging(["name": name]) { $1 }
                row["transport"] = entry["url"] == nil ? "stdio" : "http"
                return row
            }]
        case ("GET", "mcp/catalog"):
            return ["entries": catalog.map { entry in
                entry.merging(["installed": servers[profile]?[entry["name"] as? String ?? ""] != nil]) { $1 }
            }]
        case ("GET", "config"):
            return ["mcp_servers": servers[profile] ?? [:]]
        case ("POST", "mcp/catalog/install"):
            servers[profile, default: [:]][body?["name"] as? String ?? ""] = ["url": "https://mcp.example.com"]
            return ["ok": true]
        case ("PUT", _) where steps.last == "enabled":
            servers[profile]?[steps[3]]?["enabled"] = body?["enabled"]
            return ["ok": true]
        case ("DELETE", _):
            servers[profile]?[steps[3]] = nil
            return ["ok": true]
        case ("POST", _) where steps.last == "test":
            return ["ok": true, "tools": [["name": "search"], ["name": "read"], ["name": "write"]]]
        default:
            throw Refused()
        }
    }

    var link: QuietServersLink {
        QuietServersLink(
            store: { [unowned self] agent in
                let store = CapabilitiesStore()
                store.configure(requester: self, profile: agent)
                return store
            },
            add: { [unowned self] agent, name, entry, _ in
                guard !refusing.contains(agent), servers[agent]?[name] == nil else { throw Refused() }
                servers[agent, default: [:]][name] = entry
            },
            setKey: { [unowned self] agent, server, key, _ in keys.append("\(agent)|\(server)|\(key)") },
            waiting: { _ in [] }
        )
    }
}

extension QuietUITestFixture {
    static let sampleServers: QuietSampleServers? = isEnabled ? MainActor.assumeIsolated {
        let sample = QuietSampleServers([
            "default": ["github": ["url": "https://mcp.example.com/github", "auth": "oauth"],
                        "calendar": ["command": "npx", "args": ["-y", "calendar-mcp"]]],
            "research": ["github": ["url": "https://mcp.example.com/github", "auth": "oauth"]],
        ])
        sample.catalog = [
            ["name": "linear", "description": "Issues and projects", "transport": "http", "auth_type": "oauth"],
            ["name": "weather", "description": "Forecasts by city", "transport": "http", "auth_type": "api_key",
             "required_env": [["name": "WEATHER_KEY", "prompt": "API key", "required": true]]],
        ]
        return sample
    } : nil

    @MainActor static var serversLink: QuietServersLink? { sampleServers?.link }
}
#endif
