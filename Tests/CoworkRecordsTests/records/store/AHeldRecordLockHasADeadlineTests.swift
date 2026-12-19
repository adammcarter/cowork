import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

@Suite("records.store.a-held-record-lock-has-a-deadline", .timeLimit(.minutes(1)))
struct AHeldRecordLockHasADeadlineTests {
  // @use-case:records.store.a-held-record-lock-has-a-deadline#unit-tests.a-daemon-stop-surfaces-the-record-lock-timeout
  @Test func `a daemon stop surfaces the record lock timeout`() async throws {
    let root = try TemporaryRoot()
    let stage = try DaemonStage()
    let records = FileRecordStore(root: root.url, clock: stage.clock)
    let launches = MockControlledLaunchers(records: records)
    let rig = DaemonRig(stage: stage, records: records, launchers: launches)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await session.until { $0.greeting != nil })
    let id = DaemonStage.id(1)
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await launches.until { $0.handles.count == 1 })
    let held = try await FileDispatchExclusion(root: root.url, clock: ManualClock()).take(id)
    await rig.signals.deliverStop()
    await stage.clock.parked(atLeast: 2)
    stage.clock.advance(by: .seconds(5))
    let departure = await task.value
    held.release()
    for handle in await launches.handles {
      await handle.finish()
    }
    if case let .refused(message, status) = departure {
      #expect(message.contains(id.value))
      #expect(message.contains("5.0 seconds"))
      #expect(status == 74)
    } else {
      Issue.record("a timed-out stop must surface the storage refusal")
    }
  }

  // @use-case:end records.store.a-held-record-lock-has-a-deadline#unit-tests.a-daemon-stop-surfaces-the-record-lock-timeout

  // @use-case:records.store.a-held-record-lock-has-a-deadline#unit-tests.a-held-lock-refuses-after-five-seconds-of-injected-time
  @Test func `a held lock refuses after five seconds of injected time`() async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let held = try await FileDispatchExclusion(root: root.url, clock: ManualClock()).take(id)
    defer { held.release() }
    let clock = ManualClock()
    let result = Observed<RecordStoreFailure>()
    let exclusion: any DispatchExcluding = FileDispatchExclusion(root: root.url, clock: clock)
    let waiting = Task {
      do throws(RecordStoreFailure) {
        let won = try await exclusion.take(id)
        won.release()
      } catch { await result.put(error) }
    }
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(5))
    await waiting.value
    #expect(await result.value != nil)
    let refusal = await result.value
    waiting.cancel()
    await waiting.value
    guard case let .unwritable(named, reason)? = refusal else {
      Issue.record("expected a lock deadline refusal")
      return
    }
    #expect(named == id)
    #expect(reason.contains(id.value))
    #expect(reason.contains("5.0 seconds"))
    #expect(reason.contains(".lock"))
  }

  // @use-case:end records.store.a-held-record-lock-has-a-deadline#unit-tests.a-held-lock-refuses-after-five-seconds-of-injected-time

  // @use-case:records.store.a-held-record-lock-has-a-deadline#unit-tests.release-before-the-bound-lets-the-waiter-own-the-lock
  @Test func `release before the bound lets the waiter own the lock`() async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let held = try await FileDispatchExclusion(root: root.url, clock: ManualClock()).take(id)
    let clock = ManualClock()
    let exclusion: any DispatchExcluding = FileDispatchExclusion(root: root.url, clock: clock)
    let waiting = Task { try await exclusion.take(id) }
    await clock.parked(atLeast: 1)
    held.release()
    clock.advance(by: .milliseconds(2))
    let won = try await waiting.value
    won.release()
  }
  // @use-case:end records.store.a-held-record-lock-has-a-deadline#unit-tests.release-before-the-bound-lets-the-waiter-own-the-lock
}
