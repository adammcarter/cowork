import CoworkConfig
import CoworkDaemon
import CoworkFailures
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Darwin
import Foundation

public enum BinaryRuntime {
  /// `stdio` and `worker`: one session answered through the
  /// official MCP SDK at protocol 2026-07-28, the only revision it serves.
  static func session(
    _ options: BinaryOptions,
    worker: Bool,
    on host: any BinaryHosting,
  ) async throws {
    let hello = try options.hello(on: host)
    try BinaryPaths.requireWritableRecords(hello.recordsPath)
    let identity = try workerIdentity(of: hello, worker: worker)
    let connector = SessionConnector(host: host.connection(), clock: host.clock)
    let client = try await ReconnectingDaemon.following(
      connector.connect(hello),
      hello: hello,
      connector: connector,
    )
    let greeting = try await client.attach(hello)
    // stderr is written all session long: a reader that went away must cost
    // a line, never the process.
    _ = fcntl(STDERR_FILENO, F_SETNOSIGPIPE, 1)
    let lines = StandardErrorLines()
    if case let .serving(notes, _) = greeting {
      for note in notes {
        await lines.write(HostileScalars.escaping(note))
      }
    }
    // A parent session's refused roles are said once, escaped, as it starts.
    let roles = worker ? nil : try await BinaryRoles.snapshot(from: client)
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    // Only the WORKER surface answers after its harness hangs up. `finish` is
    // the call a harness is most likely to interrupt, and a lost report makes
    // the exit code decide an outcome the worker had already declared. An
    // ordinary session keeps cancelling its in-flight calls on end of input.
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
        roles: roles?.roles ?? [],
        hangUp: hangUp,
        failures: SessionFailureLines(lines: lines),
      ),
      acknowledgingRenderedMessages: true,
      hangUp: hangUp,
      namingWaitingWorkers: identity == nil,
      diagnostics: lines,
      refusedRoles: roles?.warnings,
    ).run()
  }

  /// A worker is the dispatch its environment names, never one an argument
  /// names; without a valid one the command exits 78 before reaching the daemon.
  static func workerIdentity(of hello: SessionHello, worker: Bool) throws -> String? {
    guard worker else { return nil }
    let identity = hello.environment["COWORK_DISPATCH_ID"]
    guard identity.flatMap(DispatchID.native) != nil else {
      throw BinaryFailure(
        message: "cowork: worker.identity_missing: COWORK_DISPATCH_ID",
        status: 78,
      )
    }
    return identity
  }

  static func serve(
    _ options: BinaryOptions,
    detached: Bool = false,
    on host: any BinaryHosting,
  ) async throws {
    let hello = try options.hello(on: host)
    try BinaryPaths.requireWritableRecords(hello.recordsPath)
    let daemon = try Daemon(
      configurationPath: hello.configurationPath,
      recordsPath: hello.recordsPath,
      build: hello.build,
      executablePath: hello.executablePath ?? "",
      locking: FileLock(),
      detaching: detached ? Detacher() : ForegroundDetacher(),
      signals: SignalWatcher(),
      accepting: SocketAcceptor(
        at: SocketAddress(forConfigurationAt: hello.configurationPath),
        over: UnixListener(),
      ),
      configuration: ConfigurationFile(at: hello.configurationPath),
      records: FileRecordStore(root: URL(filePath: hello.recordsPath)),
      credentialFile: CredentialFile(besides: hello.configurationPath),
    )
    if let failure = await BinaryFailure.departure(daemon.run()) {
      throw failure
    }
  }

  static func status(_ options: BinaryOptions, on host: any BinaryHosting) async throws {
    let lines = try await daemonStatusLines(
      using: host.control(),
      configuration: options.hello(on: host).configurationPath,
    )
    for line in lines {
      print(line)
    }
  }

  static func stop(_ options: BinaryOptions, on host: any BinaryHosting) async throws {
    try await stopDaemon(
      using: host.control(),
      socket: options.hello(on: host).configurationPath,
      clock: host.clock,
    )
    print("cowork: stopped; explicit detached workers remain running")
  }
}
