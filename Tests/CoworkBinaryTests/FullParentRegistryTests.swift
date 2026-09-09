import CoworkDaemon

//: @use-case:binary.session.full_parent_registry
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.session.full_parent_registry")
struct FullParentRegistryTests {
  @Test func surfaces() {
    let daemon = FakeBinaryDaemon()
    #expect(Set(binaryTools(daemon: daemon, session: "s", worker: nil).map(\.name)).count == 13)
    #expect(Set(binaryTools(daemon: daemon, session: "s", worker: "id").map(\.name))
      == ["tell_parent", "ask_parent", "finish"])
  }
}

//: @use-case:end binary.session.full_parent_registry
