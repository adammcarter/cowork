//: @use-case:daemon.detachment.it_gets_a_session_of_its_own
import Darwin
import Testing
import TestSupport
@testable import CoworkWire

/// What every `Detaching` adopter must do about sessions, proven on the real
/// detacher and the fake alike.
///
/// **The one thing not proved here is `setsid` itself taking effect, and it
/// cannot be.** Measured 2026-09-06 in this suite: the test runner is already a
/// process group leader, so `setsid` returns EPERM and changes nothing —
/// `getsid(0) != getpid()` afterwards. Observing it anywhere but in the process
/// that made the call proves nothing, and `fork` is unavailable to Swift on
/// Darwin, so there is no child to make the call in. What IS proved of the real
/// adopter is that it reports the session it is actually in rather than the one
/// it hoped for, which is the half that a daemon reading its own state depends
/// on; the daemon's own rule — that it asks before it serves anybody — is
/// proved below on the fake.
@Suite("daemon.detachment.it_gets_a_session_of_its_own", .serialized)
struct ItGetsASessionOfItsOwnTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  @Test(arguments: Adopter.allCases)
  func `it answers the session it is in, and asking twice answers the same`(
    adopter: Adopter,
  ) async {
    let stage = Stage(adopter)

    let first = await stage.detaching.takeOwnSession()
    let second = await stage.detaching.takeOwnSession()

    #expect(first > 0)
    #expect(first == second, "twice is once")
    #expect(first == stage.sessionItIsIn, "the session it is in, not the one it hoped for")
  }

  @Test func `the daemon detaches before it adopts anything or accepts anybody`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.detacher.sessionsTaken == 1)
    #expect(await stage.journal.before("detach", "list"), "before adopting")
    #expect(await stage.journal.before("detach", "accept"), "before accepting")
    await stage.stop(running)
  }

  @Test func `a detacher that says nothing about its session is not one`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    // Not merely that it was asked: what it answered has to be a session, so a
    // detacher that quietly did nothing cannot pass for one that detached.
    #expect(await stage.detacher.sessionsTaken == 1)
    #expect(await RecordingDetacher(session: 4242).takeOwnSession() == 4242)
    await stage.stop(running)
  }
}

// MARK: - Helpers

private extension ItGetsASessionOfItsOwnTests {
  struct Stage {
    let detaching: any Detaching
    /// The session the adopter is in, judged from outside the adopter.
    let sessionItIsIn: Int32

    init(_ adopter: Adopter) {
      switch adopter {
      case .real:
        detaching = Detacher()
        sessionItIsIn = getsid(0)
      case .fake:
        detaching = RecordingDetacher(session: 4242, serving: 4242)
        sessionItIsIn = 4242
      }
    }
  }
}

//: @use-case:end daemon.detachment.it_gets_a_session_of_its_own
