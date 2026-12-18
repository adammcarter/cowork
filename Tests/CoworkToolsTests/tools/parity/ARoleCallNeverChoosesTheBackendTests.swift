import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

/// Choosing the worker is the caller's, never the template's.
@Suite("tools.parity.a-role-call-never-chooses-the-backend")
struct ARoleCallNeverChoosesTheBackendTests {
  // @use-case:tools.parity.a-role-call-never-chooses-the-backend#unit-tests.a-role-call-naming-no-backend-is-refused-and-nothing-starts
  @Test func `a role call naming no backend is refused, and nothing starts`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(Self.tool(daemon))
    let result = await tool.call(arguments: [
      "brief": "the patch",
      "workspace": .null,
      "intent": "review",
    ])
    #expect(result.value["isError"] == true)
    #expect(Self.text(result).contains("backend"))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.parity.a-role-call-never-chooses-the-backend#unit-tests.a-role-call-naming-no-backend-is-refused-and-nothing-starts

  // @use-case:tools.parity.a-role-call-never-chooses-the-backend#unit-tests.the-same-call-with-a-backend-starts-exactly-one-dispatch
  @Test func `the same call with a backend starts exactly one dispatch`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(Self.tool(daemon))
    let result = await tool.call(arguments: [
      "brief": "the patch",
      "backend": "cli",
      "workspace": .null,
      "intent": "review",
    ])
    #expect(result.value["isError"] == false)
    #expect(await daemon.recordedAsks.count == 1)
  }

  // @use-case:end tools.parity.a-role-call-never-chooses-the-backend#unit-tests.the-same-call-with-a-backend-starts-exactly-one-dispatch

  // @use-case:tools.parity.a-role-call-never-chooses-the-backend#unit-tests.backend-is-required-by-the-role-tools-own-schema
  @Test func `backend is required by the role tools own schema`() throws {
    let tool = try #require(Self.tool(MemoryToolDaemon()))
    let required = tool.schema["inputSchema"]["required"].array?.compactMap(\.string) ?? []
    #expect(required.contains("backend"))
    // And the template declares no slot that could supply one: `backend` is
    // reserved, so no role can name it and quietly fill it in.
    #expect(tool.schema["inputSchema"]["properties"]["backend"].object != nil)
  }
  // @use-case:end tools.parity.a-role-call-never-chooses-the-backend#unit-tests.backend-is-required-by-the-role-tools-own-schema
}

private extension ARoleCallNeverChoosesTheBackendTests {
  static func tool(_ daemon: MemoryToolDaemon) -> (any ToolHandling)? {
    guard let role = try? RoleTemplate.parse("""
    name = "review"
    description = "Review code"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    Review {brief}
    """, project: false) else { return nil }
    return roleTools([role], daemon: daemon, session: "s").first
  }

  static func text(_ result: ToolResult) -> String {
    result.value["content"].array?.compactMap { $0["text"].string }.joined() ?? ""
  }
}
