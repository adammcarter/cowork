import Foundation

/// A program that stands in for a worker and records what it was handed.
///
/// A shell script, because that is what a worker is from cowork's side: an
/// executable with arguments, an environment, stdin and a working directory.
/// It writes each of those beside itself, prints and exits as told, and a test
/// reads the recording rather than trusting the launcher's account.
public struct FakeHarness: Sendable {
  public struct NotRun: Error, Sendable {}

  /// What one run was handed.
  public struct Recording: Equatable, Sendable {
    public let arguments: [String]
    public let environment: [String: String]
    public let stdin: Data
    public let workingDirectory: String
  }

  public let executable: String
  private let recordings: URL

  /// - Parameters:
  ///   - root: where the script and its recording live.
  ///   - name: distinguishes several harnesses in one root.
  ///   - stdout: printed to stdout after recording; nothing by default.
  ///   - stderr: printed to stderr after recording; nothing by default.
  ///   - exit: the exit status; zero by default.
  ///   - sleepSeconds: how long to linger before exiting, for stop and timeout tests.
  public init(
    in root: TemporaryRoot,
    named name: String = "harness",
    stdout: String? = nil,
    stderr: String? = nil,
    exit status: Int32 = 0,
    sleepSeconds: Int = 0,
  ) throws {
    let directory = root.url.appendingPathComponent("harness-\(name)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let script = directory.appendingPathComponent(name)
    executable = script.path
    recordings = directory.appendingPathComponent("recording", isDirectory: true)

    let out = stdout.map { "printf '%s' \(Self.quoted($0))" } ?? ":"
    let err = stderr.map { "printf '%s' \(Self.quoted($0)) >&2" } ?? ":"
    let text = """
    #!/bin/sh
    set -u
    out=\(Self.quoted(recordings.path))
    mkdir -p "$out"
    : > "$out/arguments"
    for argument in "$@"; do printf '%s\\0' "$argument" >> "$out/arguments"; done
    env -0 > "$out/environment"
    cat > "$out/stdin"
    pwd -P > "$out/cwd"
    \(out)
    \(err)
    sleep \(sleepSeconds)
    exit \(status)

    """
    try Data(text.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
  }

  /// What the most recent run was handed.
  public func recording() throws -> Recording {
    guard FileManager.default.fileExists(atPath: recordings.appendingPathComponent("cwd").path)
    else {
      throw NotRun()
    }
    var environment: [String: String] = [:]
    for entry in try nulSeparated("environment") {
      guard let equals = entry.firstIndex(of: "=") else { continue }
      environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
    }
    return try Recording(
      arguments: nulSeparated("arguments"),
      environment: environment,
      stdin: Data(contentsOf: recordings.appendingPathComponent("stdin")),
      workingDirectory: String(
        contentsOf: recordings.appendingPathComponent("cwd"),
        encoding: .utf8,
      )
      .trimmingCharacters(in: .newlines),
    )
  }

  private func nulSeparated(_ name: String) throws -> [String] {
    let data = try Data(contentsOf: recordings.appendingPathComponent(name))
    guard !data.isEmpty else { return [] }
    return data.split(separator: 0, omittingEmptySubsequences: false).dropLast()
      .map { String(decoding: $0, as: UTF8.self) }
  }

  /// Safe inside single quotes in sh, whatever the text holds.
  private static func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}
