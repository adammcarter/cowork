//: @use-case:workers.launch.a_launch_cannot_be_settled_twice
import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A second exit, cancel or timeout after an ending is ignored and the first
/// ending stands.
@Suite("workers.launch.a_launch_cannot_be_settled_twice")
struct ALaunchCannotBeSettledTwiceTests {
  @Test func `a timeout firing after a cancel is ignored`() async throws {
    var row = LaunchStage.minimalRow()
    row.timeoutSeconds = 1
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(60)))
    let handle = try await stage.launch()
    await handle.cancel()
    try await Task.sleep(for: .milliseconds(1500))
    #expect(try await handle.settled().state == .cancelled)
    #expect(await stage.records.read(stage.id)?.state == .cancelled)
  }

  @Test func `two cancels at once produce one ending, and the store is ended exactly once`(
  ) async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(60)))
    let observer = MockOrderedStorage(records: stage.records, output: stage.output, id: stage.id)
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": LaunchStage.minimalRow()],
      ),
      records: observer,
      output: observer,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      files: stage.files,
    )
    let handle = try await launcher.launch(stage.request(), as: "c")
    async let first: Void = handle.cancel()
    async let second: Void = handle.cancel()
    _ = await (first, second)
    #expect(try await handle.settled().state == .cancelled)
    #expect(await observer.order == ["end", "seal"], "one end, one seal, however many cancels")
  }

  @Test func `an exit arriving after a cancel does not end the store a second time`() async throws {
    let stage = LaunchStage(script: .init(lingers: .milliseconds(300)))
    let observer = MockOrderedStorage(records: stage.records, output: stage.output, id: stage.id)
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": LaunchStage.minimalRow()],
      ),
      records: observer,
      output: observer,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      files: stage.files,
    )
    let handle = try await launcher.launch(stage.request(), as: "c")
    await handle.cancel()
    try await Task.sleep(for: .milliseconds(600))
    #expect(await observer.order == ["end", "seal"])
    #expect(try await handle.settled().state == .cancelled)
  }
}

//: @use-case:end workers.launch.a_launch_cannot_be_settled_twice
