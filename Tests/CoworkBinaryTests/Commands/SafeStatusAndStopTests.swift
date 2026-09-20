import CoworkDaemon

//: @use-case:binary.daemon.safe_status_and_stop
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.daemon.safe_status_and_stop")
struct SafeStatusAndStopTests {
  @Test func `no start`() async throws {
    let control = MockDaemonControl()
    #expect(try await daemonStatus(using: control, socket: "/test") == "cowork: not running")
    try await stopDaemon(using: control, socket: "/test", delay: .zero)
    #expect(await control.signalled.isEmpty)
  }

  @Test func `addresses only peer`() async throws {
    let control = MockDaemonControl(pid: 4321)
    #expect(try await daemonStatus(using: control, socket: "/test") == "cowork: running (pid 4321)")
    #expect(await control.signalled.isEmpty)
    try await stopDaemon(using: control, socket: "/test", delay: .zero)
    #expect(await control.signalled == [4321])
  }
}

//: @use-case:end binary.daemon.safe_status_and_stop
