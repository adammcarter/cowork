import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite(
  "binary.connection.a-started-daemon-carries-no-workers-own-variables",
  .timeLimit(.minutes(1)),
)
struct AStartedDaemonCarriesNoWorkersOwnVariablesTests {
  // @use-case:binary.connection.a-started-daemon-carries-no-workers-own-variables#unit-tests.a-worker-starts-a-daemon-that-does-not-carry-its-name
  @Test func `a daemon a worker's session starts is not marked as that worker's`() async throws {
    let root = try TemporaryRoot()
    let hello = try StatedHello.says(
      environment: [
        "COWORK_DISPATCH_ID": "cw-01a",
        "COWORK_TURN_PATH": "/records/turns.jsonl",
        "COWORK_DECLARE_TOKEN": "token",
        "COWORK_CONFIG": root.configuration,
        "ORDINARY": "kept whole = yes",
      ],
      configurationPath: root.configuration,
      executablePath: environmentPrinter(in: root),
    )

    let connection = LocalConnection()
    try await connection.start(hello)
    while await connection.startupStatus() == nil {
      try await Task.sleep(for: .milliseconds(10))
    }

    let started = try String(contentsOf: printed(in: root), encoding: .utf8)
      .split(separator: "\n").map(String.init)
    #expect(await connection.startupStatus() == 0)
    #expect(!started.contains { $0.hasPrefix("COWORK_DISPATCH_ID=") })
    #expect(!started.contains { $0.hasPrefix("COWORK_TURN_PATH=") })
    #expect(!started.contains { $0.hasPrefix("COWORK_DECLARE_TOKEN=") })
    #expect(started.contains("ORDINARY=kept whole = yes"))
    #expect(started.contains("COWORK_CONFIG=\(root.configuration)"))
    #expect(started.contains("COWORK_SESSION=s_one"))
  }
  // @use-case:end binary.connection.a-started-daemon-carries-no-workers-own-variables#unit-tests.a-worker-starts-a-daemon-that-does-not-carry-its-name
}

private extension AStartedDaemonCarriesNoWorkersOwnVariablesTests {
  func printed(in root: TemporaryRoot) -> URL {
    root.url.appending(path: "environment")
  }

  /// A program standing in for the daemon: it writes down the environment it
  /// was started with and ends.
  func environmentPrinter(in root: TemporaryRoot) throws -> String {
    let program = root.url.appending(path: "cowork").path(percentEncoded: false)
    let output = printed(in: root).path(percentEncoded: false)
    try "#!/bin/sh\n/usr/bin/env > '\(output)'\n"
      .write(toFile: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program)
    return program
  }
}
