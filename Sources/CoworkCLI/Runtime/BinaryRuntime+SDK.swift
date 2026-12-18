import CoworkDaemon
import CoworkTools
import CoworkTransport
import Darwin
import Foundation

extension BinaryRuntime {
  /// `stdio --sdk`: the parent session `session(_:worker:)` serves, answered
  /// through the official MCP SDK. The same hello, attachment, roles and tools;
  /// a worker is never served this way, because the hang-up drain a worker
  /// needs is not carried here yet.
  static func sdkSession(_ options: BinaryOptions) async throws {
    let hello = try options.hello()
    try BinaryPaths.requireWritableRecords(hello.recordsPath)
    let client = try await SessionConnector(host: LocalConnection()).connect(hello)
    let greeting = try await client.attach(hello)
    if case let .serving(notes, _) = greeting {
      for note in notes {
        FileHandle.standardError.write(Data((note + "\n").utf8))
      }
    }
    let roles = try await BinaryRoles.read(from: client)
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    await sdkToolServer(
      input: DescriptorChannel(descriptor: 0),
      output: DescriptorChannel(descriptor: 1),
      daemon: client,
      hello: hello,
      handlers: binaryTools(
        daemon: client,
        session: hello.origin.session,
        worker: nil,
        roles: roles,
        hangUp: nil,
      ),
      acknowledgingRenderedMessages: true,
      namingWaitingWorkers: true,
    ).run()
  }
}
