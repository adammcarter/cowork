import CoworkDaemon
import CoworkRecords
import CoworkTransport
import Darwin
import Foundation

/// An actual session process for the cross-process acceptance suite.
@main
struct RegistryProbe {
  static func main() async throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 7, let id = DispatchID(arguments[4]) else {
      throw CocoaError(.coderReadCorrupt)
    }
    let hello = try JSONDecoder().decode(
      SessionHello.self,
      from: Data(contentsOf: URL(filePath: arguments[2])),
    )
    let channel = try connect(arguments[1])
    let wire = ConnectionWire(over: channel)
    let prefix = arguments[5]
    try await wire.send(Array(Data(contentsOf: URL(filePath: arguments[2]))))
    if arguments[6] == "start" {
      try await wire.send(Array(Data(contentsOf: URL(filePath: arguments[3]))))
    }
    let root = URL(filePath: hello.recordsPath)
    for _ in 0 ..< 5000 {
      if try await FileRecordStore(root: root).read(id) != nil {
        break
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    try await observe(id, root: root, at: prefix + ".before")
    let inspecting = Task {
      try await waitForFile(prefix + ".inspect")
      try await observe(id, root: root, at: prefix + ".intermediate")
    }
    try await wire.send(WireCoder().encode(SessionAsk.wait(
      request: "wait",
      id: id.value,
      milliseconds: 60000,
    )))
    let ending = try await receive(on: channel)
    let fresh = try await FileRecordStore(root: root).read(id)
    guard fresh?.completion != nil,
          fresh?.ending == ending else { throw CocoaError(.coderReadCorrupt) }
    try JSONEncoder().encode(fresh).write(to: URL(filePath: prefix + ".after"), options: .atomic)
    try await inspecting.value
    try await waitForFile(prefix + ".reread")
    try await observe(id, root: root, at: prefix + ".later")
    await channel.letGo()
  }
}

private extension RegistryProbe {
  static func connect(_ path: String) throws -> DescriptorChannel {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
      Darwin.close(descriptor)
      throw CocoaError(.fileReadInvalidFileName)
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard connected == 0 else {
      Darwin.close(descriptor)
      throw CocoaError(.fileReadUnknown)
    }
    return DescriptorChannel(descriptor: descriptor, owning: true)
  }

  static func receive(on channel: DescriptorChannel) async throws -> Ending {
    var frames = LineFrames()
    for await bytes in await channel.bytes() {
      for frame in frames.take(bytes) {
        guard case let .message(line) = frame,
              let answer = try? WireCoder().decode(SessionAnswer.self, from: line) else { continue }
        guard case let .waited(.ended(ending)) = answer.result
        else { throw CocoaError(.coderReadCorrupt) }
        return ending
      }
    }
    throw CocoaError(.fileReadUnknown)
  }

  static func observe(_ id: DispatchID, root: URL, at path: String) async throws {
    do {
      let fresh = try await FileRecordStore(root: root).read(id)
      try JSONEncoder().encode(fresh).write(to: URL(filePath: path), options: .atomic)
    } catch let failure as RecordStoreFailure {
      try Data("unreadable:\(failure)".utf8).write(to: URL(filePath: path), options: .atomic)
    }
  }

  static func waitForFile(_ path: String) async throws {
    for _ in 0 ..< 5000 {
      if FileManager.default.fileExists(atPath: path) {
        return
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    throw CocoaError(.fileReadNoSuchFile)
  }
}
