import CoworkConfig
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Standing plus interactive needs no special rule: the carrier lives until the
/// dispatch settles, and an interactive session settles at finish. This is the
/// one shape in this build where "every turn" is literally measurable, because
/// the resume-per-turn driver starts a fresh process for turn two.
@Suite("workers.standing.an-interactive-session-keeps-its-rules-until-the-session-settles")
struct AnInteractiveSessionKeepsItsRulesUntilTheSessionSettlesTests {
  // @use-case:workers.standing.an-interactive-session-keeps-its-rules-until-the-session-settles#unit-tests.every-turn-is-handed-the-same-carrier-and-it-survives-the-relaunch
  @Test func `every turn is handed the same carrier, and it survives the relaunch`() async throws {
    let stage = try Stage()
    let handle = try await stage.launch()
    let input = try #require(handle as? any ConversationInput)
    try #require(await eventually { await stage.awaiting() })
    let onTurnOne = try stage.read()
    #expect(onTurnOne == DenialRule.ahead(of: Stage.prose))
    _ = try await stage.records.converse(stage.id, .reply(expected: 1, text: "second"))
    try await input.send(ConversationFrame(turn: 2, message: "second"))
    #expect(await eventually { await stage.spawner.specs.count == 2 })

    let specs = await stage.spawner.specs
    for spec in specs {
      #expect(spec.arguments.contains("--rules"))
      #expect(spec.arguments.contains(stage.carrier.path))
    }
    // The prose is still there after the second process was started.
    let onTurnTwo = try stage.read()
    #expect(onTurnTwo == DenialRule.ahead(of: Stage.prose))
    try #require(await eventually { await stage.awaiting() })
    _ = try await stage.records.converse(stage.id, .finish(expected: 2))
    await input.closeInput()
    #expect(try await handle.settled().state == .succeeded)
    #expect(!FileManager.default.fileExists(atPath: stage.carrier.path))
    #expect(try await stage.records.read(stage.id)?.completion?.standingCleanup == .removed)
  }
  // @use-case:end workers.standing.an-interactive-session-keeps-its-rules-until-the-session-settles#unit-tests.every-turn-is-handed-the-same-carrier-and-it-survives-the-relaunch
}

// MARK: - Helpers

private extension AnInteractiveSessionKeepsItsRulesUntilTheSessionSettlesTests {
  struct Stage {
    static let prose = "Rules that outlive a turn 指示"
    let root: TemporaryRoot
    let records: FileRecordStore
    /// Cowork's own records root, spelled here rather than asked of the code.
    let recordsRoot: URL
    let spawner = MockSpawner(fallback: .init(stdout: Data("{\"session_id\":\"h\"}\n".utf8)))
    let id = WaitStage.mint(seed: 5)
    private let launcher: Launcher

    init() throws {
      root = try TemporaryRoot()
      recordsRoot = root.url.appending(path: "records")
      records = FileRecordStore(root: recordsRoot)
      var row = LaunchStage.minimalRow()
      row.continuationField = "session_id"
      row.standingFile = "{workspace}/standing.md"
      row.standingArgs = ["--rules", "{standing_file}"]
      row.session = Session(
        protocolName: .streamJSON,
        args: ["turn", "{task}"],
        resumeArgs: ["--again", "{resume}"],
        driver: "resume-per-turn",
      )
      launcher = Launcher(
        configuration: MockScriptedConfiguration.oneRow(row),
        records: records,
        output: FileOutputStore(root: recordsRoot),
        spawner: spawner,
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/unused",
        files: LaunchFileWriter(records: records),
        identifying: MockStatedProcessIdentity(nil),
      )
    }

    var carrier: URL {
      recordsRoot.appending(path: "standing").appending(path: id.value)
        .appending(path: "standing.md")
    }

    /// Whether the session is waiting on the caller, flattened from the store's
    /// throwing optional so a read fault reads as "not yet" rather than a crash.
    func awaiting() async -> Bool {
      guard let record = try? await records.read(id) else { return false }
      return record.conversation?.phase == .awaiting
    }

    func read() throws -> String {
      try String(contentsOf: carrier, encoding: .utf8)
    }

    func launch() async throws -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "rules on every turn",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: "first"),
          standingText: Self.prose,
          conversation: .streamJSON,
        ),
        as: "c",
      )
    }
  }
}
