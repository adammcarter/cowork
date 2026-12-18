import CoworkTransport
import Foundation

/// Runs the real executable on one MCP surface, `stdio`, `connect` or
/// `worker`, and offers it protocol revisions older than 2026-07-28.
public enum SurfaceVersionsJourney {
  /// The script's whole output, prefixed `FAILED: ` when it did not exit 0.
  public static func run(_ surface: String) async throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/python3")
    process.arguments = [PackageRoot.testFile("CoworkBinaryTests/Journeys/versions.py"), surface]
    let log = Pipe()
    process.standardOutput = log
    process.standardError = log
    try process.run()
    let channel = DescriptorChannel(descriptor: log.fileHandleForReading.fileDescriptor)
    var bytes: [UInt8] = []
    for await chunk in await channel.bytes() {
      bytes += chunk
    }
    while process.isRunning {
      try await Task.sleep(for: .milliseconds(10))
    }
    await channel.letGo()
    let text = String(decoding: bytes, as: UTF8.self)
    return process.terminationStatus == 0 ? text : "FAILED: " + text
  }
}
