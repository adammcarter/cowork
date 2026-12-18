import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.commands.declared-command-inventory")
struct DeclaredCommandInventoryTests {
  // @use-case:binary.commands.declared-command-inventory#unit-tests.declared
  @Test func declared() throws {
    #expect(BinaryCommand.configuration.subcommands.count == 8)
    #expect(try BinaryCommand.parseAsRoot([]) is ConnectCommand)
    #expect(try BinaryCommand.parseAsRoot(["worker"]) is WorkerCommand)
    #expect(throws: (any Error).self) { try BinaryCommand.parseAsRoot(["stdioo"]) }
    #expect(throws: (any Error).self) { try BinaryCommand.parseAsRoot(["monitor", "d_1"]) }
  }
  // @use-case:end binary.commands.declared-command-inventory#unit-tests.declared
}
