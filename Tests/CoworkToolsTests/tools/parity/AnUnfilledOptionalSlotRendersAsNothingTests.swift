import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Testing
import TestSupport

/// A caller with nothing for an optional slot uses the role anyway, and cowork
/// invents nothing to fill the hole.
@Suite("tools.parity.an-unfilled-optional-slot-renders-as-nothing")
struct AnUnfilledOptionalSlotRendersAsNothingTests {
  // @use-case:tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.the-optional-slot-renders-as-nothing-and-the-dispatch-still-runs
  @Test func `the optional slot renders as nothing and the dispatch still runs`() async throws {
    let daemon = MemoryToolDaemon()
    let result = await Self.call(daemon, slots: ["brief": "the patch"])
    #expect(result.value["isError"] == false)
    let launch = try #require(await Self.launch(daemon))
    #expect(launch.invocation.task == "Review the patch, focusing on ")
    #expect(launch.standingText == "Keep the patch private; skip ")
  }

  // @use-case:end tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.the-optional-slot-renders-as-nothing-and-the-dispatch-still-runs

  // @use-case:tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.both-slots-filled-render-both
  @Test func `both slots filled render both`() async throws {
    let daemon = MemoryToolDaemon()
    _ = await Self.call(daemon, slots: ["brief": "the patch", "focus": "locking"])
    let launch = try #require(await Self.launch(daemon))
    #expect(launch.invocation.task == "Review the patch, focusing on locking")
    #expect(launch.standingText == "Keep the patch private; skip locking")
  }

  // @use-case:end tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.both-slots-filled-render-both

  // @use-case:tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.an-optional-slot-present-and-empty-is-the-same-as-absent
  @Test func `an optional slot present and empty is the same as absent`() async throws {
    let daemon = MemoryToolDaemon()
    _ = await Self.call(daemon, slots: ["brief": "the patch", "focus": ""])
    let launch = try #require(await Self.launch(daemon))
    #expect(launch.invocation.task == "Review the patch, focusing on ")
  }

  // @use-case:end tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.an-optional-slot-present-and-empty-is-the-same-as-absent

  // @use-case:tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.a-required-slot-omitted-or-empty-is-refused-and-nothing-starts
  @Test(arguments: [[:], ["brief": ""], ["focus": "locking"]])
  func `a required slot omitted or empty is refused, and nothing starts`(
    slots: [String: String],
  ) async {
    let daemon = MemoryToolDaemon()
    #expect(await Self.call(daemon, slots: slots).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }
  // @use-case:end tools.parity.an-unfilled-optional-slot-renders-as-nothing#unit-tests.a-required-slot-omitted-or-empty-is-refused-and-nothing-starts
}

private extension AnUnfilledOptionalSlotRendersAsNothingTests {
  static func call(_ daemon: MemoryToolDaemon, slots: [String: String]) async -> ToolResult {
    await daemon.setResult(.started(ToolsRig.record.id))
    guard let role = try? RoleTemplate.parse("""
    name = "review"
    description = "Review code"
    standing = "Keep {brief} private; skip {focus}"
    [[slot]]
    name = "brief"
    description = "What to review"
    [[slot]]
    name = "focus"
    description = "What to look at"
    required = false
    ---
    Review {brief}, focusing on {focus}
    """, project: false),
    let tool = roleTools([role], daemon: daemon, session: "s").first
    else { return ToolResult(failure: "fault", message: "the role was not served") }
    var arguments: [String: JSON] = [
      "backend": "cli",
      "workspace": .null,
      "intent": "review",
    ]
    for (name, value) in slots {
      arguments[name] = .string(value)
    }
    return await tool.call(arguments: .object(arguments))
  }

  static func launch(_ daemon: MemoryToolDaemon) async -> LaunchRequest? {
    guard case let .startCorrelated(_, launch, _) = await daemon.recordedAsks.first
    else { return nil }
    return launch
  }
}
