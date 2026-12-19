import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Testing
import TestSupport

@Suite("tools.start.a-workspace-is-a-path-or-a-word")
struct AWorkspaceIsAPathOrAWordTests {
  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.none-is-no-directory
  @Test(arguments: [JSON.string("none"), .null])
  func `none and a JSON null both reach the launch as no directory`(workspace: JSON) async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))

    let result = await Self.start(daemon, workspace: workspace)

    #expect(result.value["isError"] == false)
    let launch = try #require(await Self.launch(daemon))
    #expect(launch.invocation.workspace == nil)
    #expect(launch.provisionWorkspace != true)
    #expect(launch.workspaceSpecified == true)
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.none-is-no-directory

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.provisioned-and-a-path-are-grants
  @Test
  func `provisioned asks for a directory and an absolute path is granted as given`()
    async throws
  {
    let provisioned = MemoryToolDaemon()
    await provisioned.setResult(.started(ToolsRig.record.id))
    _ = await Self.start(provisioned, workspace: "provisioned")
    let fresh = try #require(await Self.launch(provisioned))
    #expect(fresh.provisionWorkspace == true)
    #expect(fresh.invocation.workspace == nil)

    let granted = MemoryToolDaemon()
    await granted.setResult(.started(ToolsRig.record.id))
    _ = await Self.start(granted, workspace: "/work/tree")
    let given = try #require(await Self.launch(granted))
    #expect(given.provisionWorkspace != true)
    #expect(given.invocation.workspace == "/work/tree")
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.provisioned-and-a-path-are-grants

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.the-schema-offers-words-not-null
  @Test(arguments: ["dispatch_start", "dispatch_resume"])
  func `the schema offers a string with its words and never a null`(name: String) throws {
    let tool = try #require(writeTools(daemon: MemoryToolDaemon(), session: "s")
      .first { $0.name == name })
    let workspace = tool.schema["inputSchema"]["properties"]["workspace"]
    let words = workspace["description"].string ?? ""
    let description = tool.schema["description"].string ?? ""

    #expect(workspace["type"] == "string")
    #expect(workspace["oneOf"] == .null)
    #expect(words.contains("provisioned"))
    #expect(words.contains("none"))
    #expect(words.contains("absolute path"))
    #expect(!description.lowercased().contains("null"))
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.the-schema-offers-words-not-null

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.list-schema-offers-none
  @Test func `dispatch_list offers none for an absent workspace and never a null`() throws {
    let tool = try #require(readTools(daemon: MemoryToolDaemon(), session: "s")
      .first { $0.name == "dispatch_list" })
    let workspace = tool.schema["inputSchema"]["properties"]["workspace"]

    #expect(workspace["type"] == "string")
    #expect(workspace["description"].string?.contains("none") == true)
    #expect(!(tool.schema["description"].string ?? "").lowercased().contains("null"))
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.list-schema-offers-none

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.anything-else-is-refused-by-its-word
  @Test(arguments: [
    JSON.string("null"),
    "relative/path",
    "",
    "None",
    "/has\u{0}nul",
    1,
  ])
  func `anything else is refused by the dotted word and nothing is asked`(workspace: JSON) async {
    let daemon = MemoryToolDaemon()

    let result = await Self.start(daemon, workspace: workspace)

    #expect(result.value["isError"] == true)
    let text = Self.text(result.value)
    #expect(text.contains("workspace.unsupported:"))
    #expect(text.contains("absolute path"))
    #expect(text.contains("provisioned"))
    #expect(text.contains("none"))
    #expect(!text.contains("null"))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.anything-else-is-refused-by-its-word

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.resume-inherits-or-says-none
  @Test
  func `a resume that omits workspace inherits and one that says none grants nothing`()
    async throws
  {
    let omitted = MemoryToolDaemon()
    await omitted.setResult(.followedUp(ToolsRig.record.id))
    _ = await Self.resume(omitted, workspace: nil)
    #expect(try #require(await Self.launch(omitted)).workspaceSpecified == false)

    let none = MemoryToolDaemon()
    await none.setResult(.followedUp(ToolsRig.record.id))
    _ = await Self.resume(none, workspace: "none")
    let launch = try #require(await Self.launch(none))
    #expect(launch.workspaceSpecified == true)
    #expect(launch.invocation.workspace == nil)
    #expect(launch.provisionWorkspace != true)

    let refused = MemoryToolDaemon()
    let result = await Self.resume(refused, workspace: "null")
    #expect(Self.text(result.value).contains("workspace.unsupported:"))
    #expect(await refused.recordedAsks.isEmpty)
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.resume-inherits-or-says-none

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#unit-tests.list-none-selects-absence
  @Test func `dispatch_list reads none as an absent workspace`() async {
    let rig = ToolsRig()

    _ = await rig.call("dispatch_list", arguments: ["scope": "global", "workspace": "none"])

    let filters = await rig.daemon.filters
    #expect(filters.count == 1)
    if case .none? = filters.first?.workspace {} else {
      Issue.record("none did not select an absent workspace")
    }
    await rig.close()
  }
  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#unit-tests.list-none-selects-absence
}

private extension AWorkspaceIsAPathOrAWordTests {
  static func start(_ daemon: MemoryToolDaemon, workspace: JSON) async -> ToolResult {
    let tool = writeTools(daemon: daemon, session: "owner").first { $0.name == "dispatch_start" }
    return await tool?.call(arguments: [
      "backend": "cli",
      "task": "Work",
      "intent": "Say where",
      "workspace": workspace,
    ]) ?? ToolResult(failure: "refused", message: "no dispatch_start")
  }

  static func resume(_ daemon: MemoryToolDaemon, workspace: JSON?) async -> ToolResult {
    let tool = writeTools(daemon: daemon, session: "owner").first { $0.name == "dispatch_resume" }
    var fields: [String: JSON] = ["id": .string(ToolsRig.id), "task": "Work", "intent": "Again"]
    fields["workspace"] = workspace
    return await tool?.call(arguments: .object(fields))
      ?? ToolResult(failure: "refused", message: "no dispatch_resume")
  }

  static func launch(_ daemon: MemoryToolDaemon) async -> LaunchRequest? {
    switch await daemon.recordedAsks.last {
    case let .startCorrelated(_, launch, _), let .followUp(_, _, launch): launch
    default: nil
    }
  }

  static func text(_ result: JSON) -> String {
    result["content"].array?.compactMap { $0["text"].string }.joined() ?? ""
  }
}
