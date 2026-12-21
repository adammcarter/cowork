import CoworkTools
import MCP
import Testing
import TestSupport

/// The official SDK's `Client`, in process, drives a served cowork session
/// end to end: what it discovers, lists and calls is what a real caller sees.
@Suite(.timeLimit(.minutes(1)))
struct AnSDKClientDrivesACoworkSessionTests {
  @Test
  func `discovery names cowork, its version and the stateless revision`() async throws {
    let rig = try await SDKClientRig.connected()

    #expect(rig.connection.serverInfo?.name == "cowork")
    #expect(rig.connection.serverInfo?.version == CoworkVersion.current)
    #expect(rig.connection.protocolVersion == "2026-07-28")
    #expect(rig.connection.isStateless)
    await rig.close()
  }

  @Test
  func `tools list shows the caller's ten tools`() async throws {
    let rig = try await SDKClientRig.connected()

    let listed = try await rig.client.listTools()

    #expect(Set(listed.tools.map(\.name)) == Self.callerTools)
    #expect(listed.tools.count == 10)
    await rig.close()
  }

  @Test
  func `a plain call reaches the daemon and answers with structure`() async throws {
    let rig = try await SDKClientRig.connected()

    let answer = try await rig.client.callTool(
      name: "dispatch_list",
      arguments: ["scope": "session"],
    )

    #expect(!answer.isError)
    #expect(answer.structuredContent != nil)
    let asks = await rig.daemon.askNames
    // The session also reads the configuration's standing after a call.
    #expect(asks.filter { $0 != "configurationStanding" } == ["list"])
    await rig.close()
  }

  @Test
  func `the transcript template is listed`() async throws {
    let rig = try await SDKClientRig.connected()

    let listed = try await rig.client.listResourceTemplates()

    #expect(listed.templates.map(\.uriTemplate) == ["cowork://dispatch/{id}/{channel}"])
    await rig.close()
  }

  @Test
  func `an unknown tool is refused as the SDK's invalid-params error`() async throws {
    let rig = try await SDKClientRig.connected()

    let refusal = await #expect(throws: MCPError.self) {
      try await rig.client.callTool(name: "no_such_tool")
    }

    #expect(refusal?.code == .invalidParams)
    #expect(refusal.map { "\($0)" }?.contains("Unknown tool: no_such_tool") == true)
    await rig.close()
  }
}

private extension AnSDKClientDrivesACoworkSessionTests {
  /// What a parent session serves: the two read tools and the eight that act.
  static let callerTools: Set<String> = [
    "dispatch_status", "dispatch_list", "dispatch_start", "dispatch_resume", "dispatch_reply",
    "dispatch_finish", "dispatch_cancel", "dispatch_output", "backend_list", "backend_models",
  ]
}
