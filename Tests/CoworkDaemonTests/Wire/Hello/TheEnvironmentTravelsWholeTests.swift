//: @use-case:wire.hello.the_environment_travels_whole
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Sending a chosen subset would mean deciding, here, which of a user's own
/// variables their own worker is allowed to see — and getting that list wrong
/// is silent. The socket is owner-only in an owner-only directory and both ends
/// are the same person, so what crosses it is what that person's shell held.
@Suite("wire.hello.the_environment_travels_whole")
struct TheEnvironmentTravelsWholeTests {
  @Test func `several hundred entries arrive byte-identical`() async throws {
    var environment = ["COWORK_SESSION": "s_big"]
    for number in 1 ... 400 {
      environment["VARIABLE_\(number)"] = "value \(number)"
    }

    let heard = try await roundTripped(environment)

    #expect(heard == environment, "nothing dropped, renamed or reordered away")
  }

  @Test func `hostile strings survive as names and as values`() async throws {
    var environment: [String: String] = [:]
    for (number, hostile) in Hostile.strings.enumerated() {
      environment["NAME_\(number)"] = hostile
      environment[hostile] = "value \(number)"
    }

    let heard = try await roundTripped(environment)

    #expect(heard == environment, "no name is filtered and no value trimmed or escaped")
  }

  @Test(arguments: [
    ("an empty environment", [String: String]()),
    ("one empty value", ["EMPTY": ""]),
    ("one empty name", ["": "unnamed"]),
    ("a very large value", ["BIG": String(repeating: "b", count: 200_000)]),
  ]) func `whatever is in it, it travels whole`(
    _ what: String, environment: [String: String],
  ) async throws {
    #expect(try await roundTripped(environment) == environment, "\(what)")
  }

  @Test func `the environment is the session's own, never the reading process's`() {
    let hello = Introduction(
      of: MockStatedProcess(environment: ["ONLY": "this"]), naming: MockNamedBuilds(),
    ).hello(recordsPath: "/records", configurationPath: "/config.toml")

    #expect(hello.environment == ["ONLY": "this"])
  }
}

// MARK: - Helpers

private extension TheEnvironmentTravelsWholeTests {
  /// The environment as it comes back off a real connection.
  ///
  /// **The reader is asked for first.** A socket buffer holds a few kilobytes
  /// and an environment of several hundred entries is bigger than that, so a
  /// hello said before anybody is reading never finishes being said.
  func roundTripped(_ environment: [String: String]) async throws -> [String: String] {
    let pair = SocketPair()
    let said = Introduction(
      of: MockStatedProcess(environment: environment), naming: MockNamedBuilds(otherwise: "sha"),
    ).hello(recordsPath: "/records", configurationPath: "/config.toml")
    let line = try StatedHello.line(said)
    let session = SocketSession(over: DescriptorChannel(descriptor: pair.mine))

    async let heard = session.hello()
    await pair.theySay(line)
    let environment = try await heard.environment
    await session.close()

    return environment
  }
}

//: @use-case:end wire.hello.the_environment_travels_whole
