import CoworkToolKit
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line",
  .timeLimit(.minutes(1)),
)
struct DiagnosticsReachStderrAndTheTaskStatusLineTests {
  // @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.real-binary-startup
  @Test
  func `the real binary says a refused role once, escaped, as it starts`() async throws {
    let root = try TemporaryRoot()
    try Self.prepare(root)

    let said = try await Self.serve(root)

    let refusals = said.stderr.split(separator: "\n")
      .filter { $0.hasPrefix("cowork: warning role.refused ") }
    #expect(said.answered, "\(said.stderr)")
    #expect(refusals.count == 1, "\(said.stderr)")
    #expect(refusals.first?.contains(#"evil\u{1B}[31m\u{202E}.role"#) == true, "\(said.stderr)")
    #expect(!said.stderr.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E })
  }
  // @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#unit-tests.real-binary-startup
}

private extension DiagnosticsReachStderrAndTheTaskStatusLineTests {
  struct Said {
    let answered: Bool
    let stderr: String
  }

  /// A configuration with nothing in it, and a role directory beside it
  /// holding one file the daemon refuses, whose name carries an escape
  /// sequence and a bidi override.
  static func prepare(_ root: TemporaryRoot) throws {
    try Data("schema = 1\n".utf8).write(to: URL(filePath: root.configuration))
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600],
      ofItemAtPath: root.configuration,
    )
    let roles = root.url.appending(path: "roles")
    try FileManager.default.createDirectory(at: roles, withIntermediateDirectories: true)
    try Data("not a role".utf8).write(to: roles.appending(path: "evil\u{1B}[31m\u{202E}.role"))
  }

  /// `stdio` on real stdio: one tools/list answered, stdin closed,
  /// stderr read to its end, and the daemon it started stopped.
  static func serve(_ root: TemporaryRoot) async throws -> Said {
    let binary = try #require(PackageRoot.product("cowork"), "cowork must be built")
    let environment = [
      "COWORK_CONFIG": root.configuration,
      "COWORK_RECORDS": root.url.appending(path: "records").path,
      "COWORK_SESSION": "diagnostics",
      "HOME": root.url.path,
    ]
    let process = Process()
    process.executableURL = URL(filePath: binary)
    process.arguments = ["stdio"]
    process.environment = environment
    let input = Pipe()
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    let watchdog = Task {
      try? await Task.sleep(for: .seconds(20))
      if process.isRunning {
        process.terminate()
      }
    }
    defer { watchdog.cancel() }

    var params: [String: JSON] = [:]
    params["_meta"] = .object(ServedSessionRig.taskMeta)
    let list: JSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": .object(params)]
    try input.fileHandleForWriting.write(contentsOf: list.bytes() + [10])
    var answered = false
    for try await line in output.fileHandleForReading.bytes.lines where line.contains("\"tools\"") {
      answered = true
      break
    }
    try input.fileHandleForWriting.close()
    let stderr = try errors.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    try stop(binary, environment: environment)
    return Said(answered: answered, stderr: String(decoding: stderr, as: UTF8.self))
  }

  static func stop(_ binary: String, environment: [String: String]) throws {
    let stop = Process()
    stop.executableURL = URL(filePath: binary)
    stop.arguments = ["stop"]
    stop.environment = environment
    stop.standardOutput = FileHandle.nullDevice
    stop.standardError = FileHandle.nullDevice
    try stop.run()
    stop.waitUntilExit()
  }
}
