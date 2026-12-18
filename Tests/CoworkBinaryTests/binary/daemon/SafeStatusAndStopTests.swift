import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.daemon.safe-status-and-stop", .timeLimit(.minutes(1)))
struct SafeStatusAndStopTests {
  // @use-case:binary.daemon.safe-status-and-stop#unit-tests.no-start
  @Test func `no start`() async throws {
    let control = MockDaemonControl()
    #expect(try await daemonStatus(using: control, socket: "/test") == "cowork: not running")
    try await stopDaemon(using: control, socket: "/test", delay: .zero)
    #expect(await control.signalled.isEmpty)
  }

  // @use-case:end binary.daemon.safe-status-and-stop#unit-tests.no-start

  // @use-case:binary.daemon.safe-status-and-stop#unit-tests.addresses-only-peer
  @Test func `addresses only peer`() async throws {
    let control = MockDaemonControl(pid: 4321)
    #expect(try await daemonStatus(using: control, socket: "/test") == "cowork: running (pid 4321)")
    #expect(await control.signalled.isEmpty)
    try await stopDaemon(using: control, socket: "/test", delay: .zero)
    #expect(await control.signalled == [4321])
  }

  // @use-case:end binary.daemon.safe-status-and-stop#unit-tests.addresses-only-peer

  // @use-case:binary.daemon.safe-status-and-stop#unit-tests.status-names-the-daemon-log
  @Test(arguments: [nil, 4321] as [Int32?])
  func `status names the daemon log, escaped, and starts nothing`(pid: Int32?) async throws {
    let control = MockDaemonControl(pid: pid)
    let configuration = "/tmp/someone\u{1B}[31m/cowork/config.toml"

    let lines = try await daemonStatusLines(using: control, configuration: configuration)

    #expect(lines.count == 2)
    #expect(lines.first == (pid == nil ? "cowork: not running" : "cowork: running (pid 4321)"))
    #expect(lines.last == #"cowork: log /tmp/someone\u{1B}[31m/cowork/run/cowork-next.log"#)
    #expect(await control.signalled.isEmpty)
  }

  // @use-case:end binary.daemon.safe-status-and-stop#unit-tests.status-names-the-daemon-log

  // @use-case:binary.daemon.safe-status-and-stop#unit-tests.stop-looks-again-every-tenth-of-a-second
  @Test func `stop looks again every tenth of a second until the daemon is gone`() async throws {
    let control = MockDaemonControl(pid: 4321, lingering: 1)
    let clock = ManualClock()
    let stopping = Task {
      try await stopDaemon(using: control, socket: "/test", clock: clock)
    }

    await clock.advance(by: .milliseconds(99), onceParked: 1)
    #expect(clock.sleeping == 1, "99 ms is not yet the next look")
    clock.advance(by: .milliseconds(1))
    try await stopping.value

    #expect(await control.signalled == [4321])
    #expect(clock.sleeping == 0)
  }

  // @use-case:end binary.daemon.safe-status-and-stop#unit-tests.stop-looks-again-every-tenth-of-a-second

  // @use-case:binary.daemon.safe-status-and-stop#unit-tests.a-stop-that-outlasts-its-wait-is-said-by-its-word
  @Test func `a stop that outlasts its wait is said by its word`() async throws {
    let control = MockDaemonControl(pid: 4321, lingering: .max)

    let failure = await #expect(throws: BinaryFailure.self) {
      try await stopDaemon(using: control, socket: "/test", delay: .zero)
    }

    #expect(failure?.message == "cowork: error daemon.stop_timed_out")
    #expect(failure?.status == 69)
    #expect(await control.signalled == [4321])
  }
  // @use-case:end binary.daemon.safe-status-and-stop#unit-tests.a-stop-that-outlasts-its-wait-is-said-by-its-word
}
