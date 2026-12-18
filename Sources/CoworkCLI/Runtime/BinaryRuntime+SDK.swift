import CoworkDaemon
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Darwin
import Foundation

extension BinaryRuntime {
  /// `stdio --sdk` and `worker --sdk`: the sessions `session(_:worker:)`
  /// serves, answered through the official MCP SDK. The same hello, identity,
  /// attachment, roles and tools. A worker keeps answering what it admitted
  /// after its harness hangs up; a parent session states that the workers it
  /// launches are to be served this way too.
  static func sdkSession(_ options: BinaryOptions, worker: Bool) async throws {
    let stated = try options.hello()
    try BinaryPaths.requireWritableRecords(stated.recordsPath)
    let identity = try workerIdentity(of: stated, worker: worker)
    let hello = identity == nil ? stated.launchingWorkersThroughSDK() : stated
    let client = try await SessionConnector(host: LocalConnection()).connect(hello)
    let greeting = try await client.attach(hello)
    if case let .serving(notes, _) = greeting {
      for note in notes {
        FileHandle.standardError.write(Data((note + "\n").utf8))
      }
    }
    let roles = identity == nil ? try await BinaryRoles.read(from: client) : []
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    let hangUp = identity == nil ? nil : HangUp()
    await sdkToolServer(
      input: DescriptorChannel(descriptor: 0),
      output: DescriptorChannel(descriptor: 1),
      daemon: client,
      hello: hello,
      handlers: binaryTools(
        daemon: client,
        session: hello.origin.session,
        worker: identity,
        roles: roles,
        hangUp: hangUp,
      ),
      acknowledgingRenderedMessages: true,
      hangUp: hangUp,
      namingWaitingWorkers: identity == nil,
    ).run()
  }
}
