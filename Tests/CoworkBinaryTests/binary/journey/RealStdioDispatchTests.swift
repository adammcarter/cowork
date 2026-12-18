import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.journey.real-stdio-dispatch")
struct RealStdioDispatchTests {
  // @use-case:binary.journey.real-stdio-dispatch#unit-tests.journey
  @Test func journey() async throws {
    try await Self.prove()
  }
  // @use-case:end binary.journey.real-stdio-dispatch#unit-tests.journey
}

private extension RealStdioDispatchTests {
  static func prove() async throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/python3")
    process.arguments = [PackageRoot.testFile("CoworkBinaryTests/Journeys/journey.py")]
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
    #expect(process.terminationStatus == 0, "\(text)")
    #expect(text.contains("journey: green"), "\(text)")
  }
}
