import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

/// A second exit, cancel or timeout after an ending is ignored and the first
/// ending stands.
@Suite("workers.launch.a-launch-cannot-be-settled-twice", .timeLimit(.minutes(1)))
struct ALaunchCannotBeSettledTwiceTests {
  // @use-case:workers.launch.a-launch-cannot-be-settled-twice#unit-tests.a-timeout-firing-after-a-cancel-is-ignored
  @Test func `a timeout firing after a cancel is ignored`() async throws {
    var row = LaunchStage.minimalRow()
    row.timeoutSeconds = 1
    let clock = ManualClock()
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(60)), clock: clock)
    let handle = try await stage.launch()
    await handle.cancel()

    // Past the one-second timeout, so it fires with the cancel already in. The
    // dial is turned rather than waited out: this used to sleep for a second
    // and a half of real time to be sure the timeout had had its chance.
    clock.advance(by: .seconds(2))

    #expect(try await handle.settled().state == .cancelled)
    #expect(await stage.records.read(stage.id)?.state == .cancelled)
  }

  // @use-case:end workers.launch.a-launch-cannot-be-settled-twice#unit-tests.a-timeout-firing-after-a-cancel-is-ignored

  // @use-case:workers.launch.a-launch-cannot-be-settled-twice#unit-tests.two-cancels-at-once-produce-one-ending-and-the-store-is-ended-exactly-once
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
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(stage.request(), as: "c")
    async let first: Void = handle.cancel()
    async let second: Void = handle.cancel()
    _ = await (first, second)
    #expect(try await handle.settled().state == .cancelled)
    #expect(await observer.order == ["end", "seal"], "one end, one seal, however many cancels")
  }

  // @use-case:end workers.launch.a-launch-cannot-be-settled-twice#unit-tests.two-cancels-at-once-produce-one-ending-and-the-store-is-ended-exactly-once

  // @use-case:workers.launch.a-launch-cannot-be-settled-twice#unit-tests.an-exit-arriving-after-a-cancel-does-not-end-the-store-a-second-time
  @Test func `an exit arriving after a cancel does not end the store a second time`() async throws {
    let clock = ManualClock()
    let stage = LaunchStage(script: .init(lingers: .milliseconds(300)), clock: clock)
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
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(stage.request(), as: "c")
    await handle.cancel()

    // Past the scripted exit, so it lands with the cancel already recorded.
    // Turning the dial gives the late exit its chance at once; the six hundred
    // milliseconds this replaces were real ones, spent on every run.
    clock.advance(by: .seconds(1))

    #expect(try await handle.settled().state == .cancelled)
    #expect(await observer.order == ["end", "seal"])
  }
  // @use-case:end workers.launch.a-launch-cannot-be-settled-twice#unit-tests.an-exit-arriving-after-a-cancel-does-not-end-the-store-a-second-time
}
