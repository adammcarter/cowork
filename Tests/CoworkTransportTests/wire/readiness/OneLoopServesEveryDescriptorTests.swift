import CoworkWorkers
import Darwin
import Synchronization
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A daemon serving seven sessions must not spend seven threads on connections
/// that are merely open. Waiting on the kernel happens in one place for
/// everybody, and a connection that is idle costs nothing but a descriptor.
@Suite("wire.readiness.one-loop-serves-every-descriptor")
struct OneLoopServesEveryDescriptorTests {
  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.one-process-exit-resumes-every-subscriber-with-the-same-status
  @Test func `one process exit resumes every subscriber with the same status`() async throws {
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let readiness = Readiness()
    let waiters = [Waiter(), Waiter()]
    // The task wants the pid, not the handle. A group rather than an array of
    // tasks: both subscribers are started, the exit is provoked while they are
    // parked, and their results come back as values — no shared state to
    // collect into, which is what the waits are being asked about anyway.
    let pid = process.pid
    let outcomes = await withTaskGroup(of: Ready.self) { group in
      for waiter in waiters {
        group.addTask { await readiness.exit(of: pid, as: waiter) }
      }
      #expect(await eventually { await readiness.waitingCount == 2 })
      await process.stop(gracePeriod: .zero)
      var collected: [Ready] = []
      for await outcome in group {
        collected.append(outcome)
      }
      return collected
    }
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    #expect(outcomes.count == 2)
    #expect(outcomes.first == outcomes.last)
    for outcome in outcomes {
      #expect(isExit(outcome))
    }
    #expect(await readiness.waitingCount == 0)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.one-process-exit-resumes-every-subscriber-with-the-same-status

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.cancelling-either-process-subscriber-leaves-the-other-registered
  @Test(arguments: [0, 1])
  func `cancelling either process subscriber leaves the other registered`(
    _ cancelled: Int,
  ) async throws {
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let readiness = Readiness()
    let waiters = [Waiter(), Waiter()]
    // Unstructured tasks here, unlike the two tests either side of this one:
    // the point is cancelling ONE subscriber and leaving the other registered,
    // and a task group cancels its children together or not at all.
    let pid = process.pid
    var tasks: [Task<Ready, Never>] = []
    for index in 0 ..< 2 {
      let waiter = waiters[index]
      tasks.append(Task { [readiness, pid, waiter] in
        await readiness.exit(of: pid, as: waiter)
      })
      #expect(await eventually { await readiness.waitingCount == index + 1 })
    }
    tasks[cancelled].cancel()
    #expect(await tasks[cancelled].value == .abandoned)
    await process.stop(gracePeriod: .zero)
    let survivor = await tasks[1 - cancelled].value
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    #expect(isExit(survivor))
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.cancelling-either-process-subscriber-leaves-the-other-registered

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.one-event-resumes-both-waits-on-the-same-descriptor-and-filter
  @Test func `one event resumes both waits on the same descriptor and filter`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let waiters = [Waiter(), Waiter()]
    let descriptor = pair.mine
    let outcomes = await withTaskGroup(of: Ready.self) { group in
      for waiter in waiters {
        group.addTask { await readiness.readable(descriptor, as: waiter) }
      }
      #expect(await eventually { await readiness.waitingCount == 2 })
      await pair.theySay([1])
      var collected: [Ready] = []
      for await outcome in group {
        collected.append(outcome)
      }
      return collected
    }
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    #expect(outcomes == [.ready, .ready])
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.one-event-resumes-both-waits-on-the-same-descriptor-and-filter

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.forgetting-the-newer-subscriber-preserves-the-older-registration
  @Test func `forgetting the newer subscriber preserves the older registration`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let older = Waiter()
    let newer = Waiter()
    let outcome = Mutex<Ready?>(nil)
    let first = Task {
      let ready = await readiness.readable(pair.mine, as: older)
      outcome.withLock { $0 = ready }
    }
    #expect(await eventually { await readiness.waitingCount == 1 })
    let second = Task { await readiness.readable(pair.mine, as: newer) }
    #expect(await eventually { await readiness.waitingCount == 2 })
    await readiness.forget(newer)
    #expect(await second.value == .abandoned)
    await pair.theySay([1])
    await first.value
    #expect(outcome.withLock { $0 == .ready })
    await readiness.forget(older)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.forgetting-the-newer-subscriber-preserves-the-older-registration

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-hundred-idle-connections-cost-one-thread-not-a-hundred
  @Test func `a hundred idle connections cost one thread, not a hundred`() async {
    let before = ThreadCount.current
    let readiness = Readiness()
    let pairs = (1 ... 100).map { _ in SocketPair() }
    let waiters = pairs.map { _ in Waiter() }
    let parked = Task {
      await withTaskGroup(of: Ready.self) { group in
        for (pair, waiter) in zip(pairs, waiters) {
          group.addTask { await readiness.readable(pair.mine, as: waiter) }
        }
        for await _ in group {}
      }
    }
    #expect(await eventually { await readiness.waitingCount == 100 })
    let during = ThreadCount.current

    for waiter in waiters {
      await readiness.forget(waiter)
    }
    await parked.value

    /// The design this replaces spent one thread PER connection — a hundred here.
    /// Fewer than half of that is a different design; a few, from suites running
    /// alongside, is noise.
    #expect(during - before < 50, "\(during - before) threads appeared for 100 idle connections")
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-hundred-idle-connections-cost-one-thread-not-a-hundred

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-left-on-a-number-that-was-closed-and-reused-is-not-woken-by-the-new-owner
  @Test func `a wait left on a number that was closed and reused is not woken by the new owner`(
  ) async {
    /// A reader nobody let go of, parked on a number its owner then closed. The
    /// number goes to the next connection; that connection's bytes must wake
    /// its own waiter and NOBODY ELSE — measured 2026-09-07, when a stale
    /// waiter woke on a reused number and ate a greeting meant for somebody else.
    let readiness = Readiness()
    let stale = Waiter()
    let old = SocketPair()
    let number = old.mine
    let staleWoke = Mutex(false)
    let leftParked = Task {
      _ = await readiness.readable(number, as: stale)
      staleWoke.withLock { $0 = true }
    }
    #expect(await eventually { await readiness.waitingCount == 1 })
    old.disown(number)
    close(number)

    var new = SocketPair()
    var tries = 0
    while new.mine != number, tries < 50 {
      tries += 1
      new = SocketPair()
    }
    guard new.mine == number else { return } // the kernel did not hand the number back this time

    async let fresh = readiness.readable(new.mine, as: Waiter())
    await new.theySay([1, 2, 3])
    #expect(await fresh == .ready, "the new owner is woken")

    try? await Task.sleep(for: .milliseconds(50))
    #expect(!staleWoke.withLock { $0 }, "the stale wait stays parked; it is nobody's business now")
    await readiness.forget(stale)
    _ = await leftParked.value
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-left-on-a-number-that-was-closed-and-reused-is-not-woken-by-the-new-owner

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-is-answered-when-its-waiter-is-forgotten
  @Test func `a wait is answered when its waiter is forgotten`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let waiter = Waiter()
    async let outcome = readiness.readable(pair.mine, as: waiter)
    #expect(await eventually { await readiness.waitingCount == 1 })
    await readiness.forget(waiter)
    #expect(await outcome == .abandoned)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-is-answered-when-its-waiter-is-forgotten

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-asked-for-after-its-waiter-was-forgotten-is-answered-at-once
  @Test func `a wait asked for after its waiter was forgotten is answered at once`() async {
    /// The forgetting and the asking race, and the loser must not be a wait
    /// that never ends.
    let pair = SocketPair()
    let readiness = Readiness()
    let waiter = Waiter()
    await readiness.forget(waiter)
    #expect(await readiness.readable(pair.mine, as: waiter) == .abandoned)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-asked-for-after-its-waiter-was-forgotten-is-answered-at-once

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.forgetting-one-waiter-leaves-another-s-wait-on-the-same-descriptor-alone
  @Test func `forgetting one waiter leaves another's wait on the same descriptor alone`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let theirs = Waiter()
    async let still = readiness.readable(pair.mine, as: Waiter())
    await readiness.forget(theirs)
    await pair.theySay([1])
    #expect(await still == .ready)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.forgetting-one-waiter-leaves-another-s-wait-on-the-same-descriptor-alone

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-is-answered-when-bytes-arrive
  @Test func `a wait is answered when bytes arrive`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    async let outcome = readiness.readable(pair.mine, as: Waiter())
    await pair.theySay([1, 2, 3])
    #expect(await outcome == .ready)
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-is-answered-when-bytes-arrive

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-on-a-descriptor-the-kernel-will-not-watch-ends-at-once
  @Test func `a wait on a descriptor the kernel will not watch ends at once`() async {
    let readiness = Readiness()
    #expect(await readiness.readable(-1, as: Waiter()) == .abandoned)
  }
  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-on-a-descriptor-the-kernel-will-not-watch-ends-at-once
}

private extension OneLoopServesEveryDescriptorTests {
  func isExit(_ ready: Ready?) -> Bool {
    if case .exited = ready {
      return true
    }
    return false
  }
}
