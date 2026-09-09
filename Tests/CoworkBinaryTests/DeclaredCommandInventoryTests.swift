import CoworkDaemon

//: @use-case:binary.commands.declared_command_inventory
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.commands.declared_command_inventory")
struct DeclaredCommandInventoryTests {
  @Test func declared() throws {
    #expect(BinaryCommand.configuration.subcommands.count == 9)
    #expect(try BinaryCommand.parseAsRoot([]) is ConnectCommand)
    #expect(try BinaryCommand.parseAsRoot(["worker"]) is WorkerCommand)
    #expect(throws: (any Error).self) { try BinaryCommand.parseAsRoot(["stdioo"]) }
  }
}

//: @use-case:end binary.commands.declared_command_inventory
