import CoworkDaemon
import CoworkTransport
import Foundation

public enum BinaryIdentityJourney {
  public static func run(_ mode: String) async throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/python3")
    process.arguments = [PackageRoot.script("tests/binary-identity-journey.py"), mode]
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
