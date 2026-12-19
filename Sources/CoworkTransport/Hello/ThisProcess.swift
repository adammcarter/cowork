import Darwin
import Foundation

/// `ProcessDescribing` for the process actually running.
public struct ThisProcess: ProcessDescribing {
  public init() {}

  public var processID: Int32 {
    ProcessInfo.processInfo.processIdentifier
  }

  public var workingDirectory: String {
    FileManager.default.currentDirectoryPath
  }

  public var environment: [String: String] {
    ProcessInfo.processInfo.environment
  }

  /// From the kernel, not from `argv[0]`, and resolved through its symlinks so
  /// two names for one binary are one build.
  public var executablePath: String {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [UInt8](repeating: 0, count: Int(size) + 1)
    let said: String? = buffer.withUnsafeMutableBufferPointer { out in
      out.withMemoryRebound(to: CChar.self) { chars in
        guard _NSGetExecutablePath(chars.baseAddress, &size) == 0 else { return nil }
        return String(
          decoding: chars.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) },
          as: UTF8.self,
        )
      }
    }
    let path = said ?? CommandLine.arguments[0]
    return URL(filePath: path).resolvingSymlinksInPath().path(percentEncoded: false)
  }
}
