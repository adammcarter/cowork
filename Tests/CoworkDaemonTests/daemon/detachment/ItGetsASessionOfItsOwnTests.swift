import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// What every `Detaching` adopter must do about sessions, proven on the real
/// detacher and the fake alike.
///
/// The real runner may already lead its process group, so it cannot take a
/// session. In that state the real adopter must refuse by name; a successful
/// adopter must lead its own session, and the success assertions below all apply.
@Suite("daemon.detachment.it-gets-a-session-of-its-own", .serialized)
struct ItGetsASessionOfItsOwnTests {
  // @use-case:daemon.detachment.it-gets-a-session-of-its-own#unit-tests.it-answers-the-session-it-is-in-and-asking-twice-answers-the-same
  @Test(arguments: Adopter.allCases)
  private func `it answers the session it is in, and asking twice answers the same`(
    adopter: Adopter,
  ) async throws {
    let stage = Stage(adopter)
    if adopter == .real, getpgrp() == getpid(), getsid(0) != getpid() {
      await #expect(throws: DetachRefusal.self) { try await stage.detaching.takeOwnSession() }
      #expect(getsid(0) != getpid(), "refusal leaves the original session unchanged")
      return
    }

    let first = try await stage.detaching.takeOwnSession()
    let second = try await stage.detaching.takeOwnSession()

    #expect(first > 0)
    #expect(first == second, "twice is once")
    #expect(first == stage.sessionItIsIn, "the session it is in, not the one it hoped for")
  }

  // @use-case:end daemon.detachment.it-gets-a-session-of-its-own#unit-tests.it-answers-the-session-it-is-in-and-asking-twice-answers-the-same

  // @use-case:daemon.detachment.it-gets-a-session-of-its-own#unit-tests.the-daemon-detaches-before-it-adopts-anything-or-accepts-anybody
  @Test func `the daemon detaches before it adopts anything or accepts anybody`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.detacher.sessionsTaken == 1)
    #expect(await stage.journal.before("detach", "list"), "before adopting")
    #expect(await stage.journal.before("detach", "accept"), "before accepting")
    await stage.stop(running)
  }

  // @use-case:end daemon.detachment.it-gets-a-session-of-its-own#unit-tests.the-daemon-detaches-before-it-adopts-anything-or-accepts-anybody

  // @use-case:daemon.detachment.it-gets-a-session-of-its-own#unit-tests.a-detacher-that-says-nothing-about-its-session-is-not-one
  @Test func `a detacher that says nothing about its session is not one`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    // Not merely that it was asked: what it answered has to be a session, so a
    // detacher that quietly did nothing cannot pass for one that detached.
    #expect(await stage.detacher.sessionsTaken == 1)
    #expect(await MockRecordingDetacher(session: 4242).takeOwnSession() == 4242)
    await stage.stop(running)
  }
  // @use-case:end daemon.detachment.it-gets-a-session-of-its-own#unit-tests.a-detacher-that-says-nothing-about-its-session-is-not-one
}

// MARK: - Helpers

private extension ItGetsASessionOfItsOwnTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  struct Stage {
    let detaching: any Detaching
    /// The session the adopter is in, judged from outside the adopter.
    let sessionItIsIn: Int32

    init(_ adopter: Adopter) {
      switch adopter {
      case .real:
        detaching = Detacher()
        sessionItIsIn = getpid()
      case .fake:
        detaching = MockRecordingDetacher(session: 4242, serving: 4242)
        sessionItIsIn = 4242
      }
    }
  }
}
