import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.the-session-names-its-client-once", .timeLimit(.minutes(1)))
struct TheSessionNamesItsClientOnceTests {
  // @use-case:tools.sdk-session.the-session-names-its-client-once#unit-tests.first-request-names-the-client
  @Test(arguments: Self.firstRequests, [true, false])
  func `the first request that names the client says it once, with whether it runs tasks`(
    first: (method: String, params: [String: JSON]),
    isDeclaringTasks: Bool,
  ) async {
    let rig = Self.session()

    let answer = await Self.ask(
      rig,
      first.method,
      params: first.params,
      client: Self.client,
      isDeclaringTasks: isDeclaringTasks,
    )

    let tasks = isDeclaringTasks ? "yes" : "no"
    #expect(await Self.identified(rig)
      == ["cowork: info client.identified tasks=\(tasks) name=claude-code version=2.1.0"])
    #expect(answer["result"] != .null)
    #expect(answer["error"] == .null)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-session-names-its-client-once#unit-tests.first-request-names-the-client

  // @use-case:tools.sdk-session.the-session-names-its-client-once#unit-tests.said-once
  @Test
  func `later requests, naming the same client or another, say nothing more`() async {
    let rig = Self.session()

    _ = await Self.ask(rig, "server/discover", client: Self.client)
    _ = await Self.ask(rig, "tools/call", params: Self.list, client: Self.client)
    _ = await Self.ask(rig, "server/discover", client: ["name": "someone-else", "version": "9"])

    let lines = await Self.identified(rig)
    #expect(lines.count == 1, "\(lines)")
    #expect(lines.first?.hasSuffix("name=claude-code version=2.1.0") == true)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-session-names-its-client-once#unit-tests.said-once

  // @use-case:tools.sdk-session.the-session-names-its-client-once#unit-tests.unnamed-says-nothing
  @Test
  func `requests that name no client say nothing, until one does`() async {
    let rig = Self.session()

    _ = await Self.ask(rig, "server/discover", client: nil)
    _ = await Self.ask(rig, "tools/call", params: Self.list, client: nil)
    let before = await Self.identified(rig)
    _ = await Self.ask(rig, "server/discover", client: Self.client)

    #expect(before.isEmpty, "\(before)")
    #expect(await Self.identified(rig)
      == ["cowork: info client.identified tasks=no name=claude-code version=2.1.0"])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-session-names-its-client-once#unit-tests.unnamed-says-nothing

  // @use-case:tools.sdk-session.the-session-names-its-client-once#unit-tests.hostile-name-stays-one-line
  @Test
  func `a hostile name and version are escaped and bounded on one line`() async throws {
    let rig = Self.session()

    _ = await Self.ask(
      rig,
      "server/discover",
      client: ["name": .string(Self.hostile), "version": .string(Self.hostile)],
    )

    let lines = await Self.identified(rig)
    let line = try #require(lines.first)
    #expect(lines.count == 1)
    #expect(line.hasPrefix("cowork: info client.identified tasks=no name="))
    #expect(line.contains(#"\u{1B}[31m"#) && line.contains(#"\u{202E}"#))
    #expect(!line.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" })
    #expect(line.components(separatedBy: "…[truncated]").count == 3, "both fields are cut")
    #expect(line.utf8.count < 2 * Excerpt.ceiling + 100)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.the-session-names-its-client-once#unit-tests.hostile-name-stays-one-line
}

private extension TheSessionNamesItsClientOnceTests {
  static let client: JSON = ["name": "claude-code", "version": "2.1.0"]

  /// A client's text: an escape sequence, a bidi override, a line break and a
  /// length past the echo bound.
  static let hostile = "\u{1B}[31mevil\u{202E}\n" + String(repeating: "x", count: 2000)

  static let list: [String: JSON] = ["name": "dispatch_list", "arguments": [:]]

  /// The two kinds of first request: the SDK's own discovery, and a tool call.
  static let firstRequests: [(method: String, params: [String: JSON])] = [
    ("server/discover", [:]),
    ("tools/call", list),
  ]

  static func session() -> ServedSessionRig {
    let daemon = MockTaskDaemon()
    return ServedSessionRig(
      daemon: daemon,
      handlers: readTools(daemon: daemon, session: ToolsRig.hello.origin.session),
    )
  }

  /// Sends one 2026-07-28 request whose `_meta` names `client`, or names no
  /// client when it is nil, and waits for its answer.
  static func ask(
    _ rig: ServedSessionRig,
    _ method: String,
    params: [String: JSON] = [:],
    client: JSON?,
    isDeclaringTasks: Bool = false,
  ) async -> JSON {
    var meta: [String: JSON] = [
      "io.modelcontextprotocol/protocolVersion": "2026-07-28",
      "io.modelcontextprotocol/clientCapabilities": isDeclaringTasks
        ? ["extensions": ["io.modelcontextprotocol/tasks": [:]]]
        : [:],
    ]
    meta["io.modelcontextprotocol/clientInfo"] = client
    var params = params
    params["_meta"] = .object(meta)
    let id = JSON.string(UUID().uuidString)
    let request: JSON = [
      "jsonrpc": "2.0", "id": id, "method": .string(method), "params": .object(params),
    ]
    if let bytes = try? request.bytes() {
      rig.input.arrive(bytes + [10])
    }
    return await rig.response(id: id)
  }

  /// Every client.identified line the session said.
  static func identified(_ rig: ServedSessionRig) async -> [String] {
    await rig.diagnostics.lines.filter { $0.hasPrefix("cowork: info client.identified") }
  }
}
