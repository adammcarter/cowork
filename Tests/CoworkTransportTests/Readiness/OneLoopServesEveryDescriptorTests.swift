//: @use-case:wire.readiness.one_loop_serves_every_descriptor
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
@Suite("wire.readiness.one_loop_serves_every_descriptor")
struct OneLoopServesEveryDescriptorTests {
  @Test func `one process exit resumes every subscriber with the same status`() async throws {
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let readiness = Readiness()
    let waiters = [Waiter(), Waiter()]
    let observed = Mutex<[Ready]>([])
    // The task needs the pid, not the handle. Capturing the handle made this
    // a closure the compiler could not prove safe to send — and capturing an
    // existential to read one Int off it was never the intent.
    let pid = process.pid
    var tasks: [Task<Void, Never>] = []
    for waiter in waiters {
      // Bound to a local first. In argument position the closure is inferred
      // as plain `() async -> Void` and refused as a sending value; bound to a
      // `let`, the same closure is inferred `@Sendable` and accepted.
      let task = Task {
        let ready = await readiness.exit(of: pid, as: waiter)
        observed.withLock { $0.append(ready) }
      }
      tasks.append(task)
    }
    #expect(await eventually { await readiness.waitingCount == 2 })
    await process.stop(gracePeriod: .zero)
    for task in tasks {
      await task.value
    }
    #expect(observed.withLock { $0.count == 2 })
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    let outcomes = observed.withLock { $0 }
    #expect(outcomes.count == 2)
    #expect(outcomes.first == outcomes.last)
    for outcome in outcomes {
      #expect(isExit(outcome))
    }
    #expect(await readiness.waitingCount == 0)
  }

  @Test(arguments: [0, 1])
  func `cancelling either process subscriber leaves the other registered`(
    _ cancelled: Int,
  ) async throws {
    let process = try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/bin/sleep", arguments: ["600"], environment: [:],
    ))
    let readiness = Readiness()
    let waiters = [Waiter(), Waiter()]
    let outcomes = Mutex<[Int: Ready]>([:])
    let pid = process.pid
    var tasks: [Task<Void, Never>] = []
    for index in 0 ..< 2 {
      let waiter = waiters[index]
      let task = Task {
        let result = await readiness.exit(of: pid, as: waiter)
        outcomes.withLock { $0[index] = result }
      }
      tasks.append(task)
      #expect(await eventually { await readiness.waitingCount == index + 1 })
    }
    tasks[cancelled].cancel()
    await tasks[cancelled].value
    #expect(outcomes.withLock { $0[cancelled] == .abandoned })
    await process.stop(gracePeriod: .zero)
    await tasks[1 - cancelled].value
    #expect(outcomes.withLock { $0[1 - cancelled] != nil })
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    #expect(isExit(outcomes.withLock { $0[1 - cancelled] }))
  }

  @Test func `one event resumes both waits on the same descriptor and filter`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let outcomes = Mutex<[Ready]>([])
    let waiters = [Waiter(), Waiter()]
    let descriptor = pair.mine
    var tasks: [Task<Void, Never>] = []
    for waiter in waiters {
      let task = Task {
        let outcome = await readiness.readable(descriptor, as: waiter)
        outcomes.withLock { $0.append(outcome) }
      }
      tasks.append(task)
    }
    #expect(await eventually { await readiness.waitingCount == 2 })
    await pair.theySay([1])
    for task in tasks {
      await task.value
    }
    #expect(outcomes.withLock { $0.count == 2 })
    for waiter in waiters {
      await readiness.forget(waiter)
    }
    #expect(outcomes.withLock { $0 } == [.ready, .ready])
  }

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

  @Test func `a wait is answered when its waiter is forgotten`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let waiter = Waiter()
    async let outcome = readiness.readable(pair.mine, as: waiter)
    #expect(await eventually { await readiness.waitingCount == 1 })
    await readiness.forget(waiter)
    #expect(await outcome == .abandoned)
  }

  @Test func `a wait asked for after its waiter was forgotten is answered at once`() async {
    /// The forgetting and the asking race, and the loser must not be a wait
    /// that never ends.
    let pair = SocketPair()
    let readiness = Readiness()
    let waiter = Waiter()
    await readiness.forget(waiter)
    #expect(await readiness.readable(pair.mine, as: waiter) == .abandoned)
  }

  @Test func `forgetting one waiter leaves another's wait on the same descriptor alone`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    let theirs = Waiter()
    async let still = readiness.readable(pair.mine, as: Waiter())
    await readiness.forget(theirs)
    await pair.theySay([1])
    #expect(await still == .ready)
  }

  @Test func `a wait is answered when bytes arrive`() async {
    let pair = SocketPair()
    let readiness = Readiness()
    async let outcome = readiness.readable(pair.mine, as: Waiter())
    await pair.theySay([1, 2, 3])
    #expect(await outcome == .ready)
  }

  @Test func `a wait on a descriptor the kernel will not watch ends at once`() async {
    let readiness = Readiness()
    #expect(await readiness.readable(-1, as: Waiter()) == .abandoned)
  }
}

private extension OneLoopServesEveryDescriptorTests {
  func isExit(_ ready: Ready?) -> Bool {
    if case .exited = ready {
      return true
    }
    return false
  }
}

//: @use-case:end wire.readiness.one_loop_serves_every_descriptor
