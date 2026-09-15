import CoworkDaemon

//: @use-case:binary.daemon.foreground_composition
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.daemon.foreground_composition")
struct ForegroundCompositionTests {
  @Test func departures() {
    #expect(BinaryFailure.departure(.stopped) == nil)
    #expect(BinaryFailure.departure(.alreadyServed) == nil)
    #expect(BinaryFailure.departure(.refused(message: "storage", status: 74))
      == BinaryFailure(message: "storage", status: 74))
  }
}

//: @use-case:end binary.daemon.foreground_composition
