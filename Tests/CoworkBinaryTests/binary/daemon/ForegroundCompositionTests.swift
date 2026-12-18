import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.daemon.foreground-composition")
struct ForegroundCompositionTests {
  // @use-case:binary.daemon.foreground-composition#unit-tests.departures
  @Test func departures() {
    #expect(BinaryFailure.departure(.stopped) == nil)
    #expect(BinaryFailure.departure(.alreadyServed) == nil)
    #expect(BinaryFailure.departure(.refused(message: "storage", status: 74))
      == BinaryFailure(message: "storage", status: 74))
  }
  // @use-case:end binary.daemon.foreground-composition#unit-tests.departures
}
