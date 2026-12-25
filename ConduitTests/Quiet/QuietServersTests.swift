import XCTest
@testable import Conduit

/// One list of MCP servers for every agent, over upstream's store for each.
@MainActor
final class QuietServersTests: XCTestCase {
    private func model(_ hermes: QuietSampleServers, _ agents: String...) async -> QuietServersModel {
        let model = QuietServersModel()
        await model.follow(hermes.link, agents: agents.map { QuietTeammate(id: $0, name: $0.capitalized, role: "") })
        return model
    }

    func testTheListIsEveryAgentsServersOnce() async {
        let hermes = QuietSampleServers(["ada": ["git": ["url": "https://a"], "files": ["command": "x", "enabled": false]],
                                         "bo": ["git": ["url": "https://a"]]])
        let model = await model(hermes, "ada", "bo")
        XCTAssertEqual(model.names, ["files", "git"])
        XCTAssertEqual(model.users(of: "git").map(\.id), ["ada", "bo"])
        XCTAssertEqual(model.status("files", "ada"), .off)
        XCTAssertEqual(model.status("files", "bo"), .absent)
        XCTAssertEqual(QuietServerWords.who(["Ada", "Bo"], of: 2), "All agents")
        XCTAssertEqual(QuietServerWords.who([], of: 2), "Off")
    }

    func testAllAgentsAddsItWhereItIsMissingAsItIsWritten() async throws {
        let hermes = QuietSampleServers(["ada": ["git": ["url": "https://a", "timeout": 9]], "bo": [:],
                                         "cy": ["git": ["url": "https://own", "enabled": false]]])
        let model = await model(hermes, "ada", "bo", "cy")
        let failures = try await model.set("git", on: true, for: ["ada", "bo", "cy"])
        XCTAssertEqual(failures, [])
        XCTAssertEqual(hermes.servers["bo"]?["git"]?["url"] as? String, "https://a")
        XCTAssertEqual(hermes.servers["bo"]?["git"]?["timeout"] as? Int, 9)
        XCTAssertEqual(hermes.servers["cy"]?["git"]?["url"] as? String, "https://own", "its own entry stays")
        XCTAssertEqual(hermes.servers["cy"]?["git"]?["enabled"] as? Bool, true)
        XCTAssertEqual(model.users(of: "git").count, 3)

        _ = try await model.set("git", on: false, for: ["bo"])
        XCTAssertEqual(model.status("git", "bo"), .off)
        XCTAssertTrue(model.status("git", "ada").isOn, "only for the one chosen")
    }

    func testOneAgentsRefusalLeavesTheOthersChanged() async throws {
        let hermes = QuietSampleServers(["ada": ["git": ["url": "https://a"]], "bo": [:], "cy": [:]])
        hermes.refusing = ["bo"]
        let model = await model(hermes, "ada", "bo", "cy")
        let failures = try await model.set("git", on: true, for: ["bo", "cy"])
        XCTAssertEqual(failures.map(\.agent), ["Bo"])
        XCTAssertEqual(model.users(of: "git").map(\.id), ["ada", "cy"])
        XCTAssertTrue(model.changing.isEmpty)
    }

    /// A key belongs to one agent, so a copy asks for it rather than fail later.
    func testAServerThatReadsAKeyAsksForItFirst() async throws {
        let hermes = QuietSampleServers(["ada": ["git": ["url": "https://a", "headers": ["Authorization": "Bearer ${GIT_KEY}"]]],
                                         "bo": [:]])
        let model = await model(hermes, "ada", "bo")
        do {
            _ = try await model.set("git", on: true, for: ["bo"])
            XCTFail("asks")
        } catch let ask as QuietServersModel.NeedsKeys {
            XCTAssertEqual(ask.names, ["GIT_KEY"])
        }
        XCTAssertNil(hermes.servers["bo"]?["git"])
        _ = try await model.set("git", on: true, for: ["bo"], keys: ["GIT_KEY": "k"])
        XCTAssertEqual(hermes.keys, ["bo|git|GIT_KEY"])
        XCTAssertTrue(model.status("git", "bo").isOn)
        XCTAssertEqual(QuietServersModel.references(in: ["command": "${HOME}/x", "args": ["${B}", "${A}"]]), ["A", "B"])
    }

    func testAddingAndRemovingReachTheChosenAgents() async throws {
        let hermes = QuietSampleServers(["ada": [:], "bo": [:]])
        hermes.catalog = [["name": "linear"]]
        let model = await model(hermes, "ada", "bo")
        XCTAssertEqual(model.catalog.map(\.name), ["linear"])
        _ = try await model.add("mine", entry: ["url": "https://m"], token: nil, for: ["ada"])
        let entry = try XCTUnwrap(model.catalog.first)
        let failures = await model.install(entry, keys: [:], for: ["ada", "bo"])
        XCTAssertEqual(failures, [])
        XCTAssertEqual(hermes.servers["bo"]?.keys.sorted(), ["linear"])
        XCTAssertEqual(model.names, ["linear", "mine"])
        XCTAssertEqual(model.catalog, [], "everyone has it")

        hermes.refusing = ["ada", "bo"]
        do {
            _ = try await model.add("other", entry: ["url": "https://o"], token: nil, for: ["ada", "bo"])
            XCTFail("the form stays open when nobody took it")
        } catch {}
        hermes.refusing = []
        let left = await model.remove("linear")
        XCTAssertEqual(left, [])
        XCTAssertEqual(model.names, ["mine"])
    }
}
