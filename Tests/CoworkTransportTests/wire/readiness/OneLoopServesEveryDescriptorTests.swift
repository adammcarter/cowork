import Darwin
import Synchronization
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A daemon serving seven sessions must not spend seven threads on connections
/// that are merely open. Waiting on the kernel happens in one place for
/// everybody, and a connection that is idle costs nothing but a descriptor.
@Suite("wire.readiness.one-loop-serves-every-descriptor", .timeLimit(.minutes(1)))
struct OneLoopServesEveryDescriptorTests {
  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.one-event-resumes-both-waits-on-the-same-descriptor-and-filter
  @Test func `one event resumes both waits on the same descriptor and filter`() async {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let readiness = Readiness(watching: watcher)
    let waiters = [Waiter(), Waiter()]
    let descriptor = pair.mine
    let outcomes = await withTaskGroup(of: Ready.self) { group in
      for waiter in waiters {
        group.addTask { await readiness.readable(descriptor, as: waiter) }
      }
      #expect(await watcher.until(Readiness.waitingKey, is: 2))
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
    let watcher = MockCountWatcher()
    let readiness = Readiness(watching: watcher)
    let older = Waiter()
    let newer = Waiter()
    let outcome = Mutex<Ready?>(nil)
    let first = Task {
      let ready = await readiness.readable(pair.mine, as: older)
      outcome.withLock { $0 = ready }
    }
    #expect(await watcher.until(Readiness.waitingKey, is: 1))
    let second = Task { await readiness.readable(pair.mine, as: newer) }
    #expect(await watcher.until(Readiness.waitingKey, is: 2))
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
    let watcher = MockCountWatcher()
    let readiness = Readiness(watching: watcher)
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
    #expect(await watcher.until(Readiness.waitingKey, is: 100))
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
    let watcher = MockCountWatcher()
    let readiness = Readiness(watching: watcher)
    let stale = Waiter()
    let old = SocketPair()
    let number = old.mine
    let leftParked = Task { await readiness.readable(number, as: stale) }
    #expect(await watcher.until(Readiness.waitingKey, is: 1))
    old.disown(number)
    close(number)

    var new = SocketPair()
    var tries = 0
    while new.mine != number, tries < 50 {
      tries += 1
      new = SocketPair()
    }
    guard new.mine == number else {
      // The kernel did not hand the number back this time.
      await readiness.forget(stale)
      return
    }

    async let fresh = readiness.readable(new.mine, as: Waiter())
    await new.theySay([1, 2, 3])
    #expect(await fresh == .ready, "the new owner is woken")

    // Forgotten only now, after the new owner's bytes were seen: had those
    // bytes woken it, it would already have answered ready, and a forget
    // finds nothing parked to abandon.
    await readiness.forget(stale)
    #expect(
      await leftParked.value == .abandoned,
      "the stale wait stayed parked; it is nobody's business now",
    )
  }

  // @use-case:end wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-left-on-a-number-that-was-closed-and-reused-is-not-woken-by-the-new-owner

  // @use-case:wire.readiness.one-loop-serves-every-descriptor#unit-tests.a-wait-is-answered-when-its-waiter-is-forgotten
  @Test func `a wait is answered when its waiter is forgotten`() async {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let readiness = Readiness(watching: watcher)
    let waiter = Waiter()
    async let outcome = readiness.readable(pair.mine, as: waiter)
    #expect(await watcher.until(Readiness.waitingKey, is: 1))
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
