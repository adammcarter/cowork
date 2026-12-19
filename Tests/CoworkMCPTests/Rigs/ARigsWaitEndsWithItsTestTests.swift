import Testing
import TestSupport

/// A rig's wait for its session to end gives way when the test waiting on it
/// is cancelled, as by its suite's time limit, so a session held open never
/// holds the test past that limit.
@Suite(.timeLimit(.minutes(1)))
struct ARigsWaitEndsWithItsTestTests {
  @Test
  func `a wait on a worker session held past its drain ends when its task is cancelled`() async {
    let clock = ManualClock()
    let held = MockHeldTool()
    let rig = WorkerRig(clock: clock, custom: [held])
    await rig.sendCall("held", id: 1)
    await held.called(times: 1)
    rig.hangUpInput()
    await clock.parked(atLeast: 1)

    let waiting = Task {
      await rig.ended()
    }
    waiting.cancel()
    await waiting.value

    clock.advance(by: .seconds(30))
    await rig.ended()
  }
}
