import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.session.full-parent-registry")
struct FullParentRegistryTests {
  // @use-case:binary.session.full-parent-registry#unit-tests.surfaces
  @Test func surfaces() {
    let daemon = MockBinaryDaemon()
    #expect(Set(binaryTools(daemon: daemon, session: "s", worker: nil).map(\.name)).count == 13)
    #expect(Set(binaryTools(daemon: daemon, session: "s", worker: "id").map(\.name))
      == ["tell_parent", "ask_parent", "finish"])
  }
  // @use-case:end binary.session.full-parent-registry#unit-tests.surfaces
}
