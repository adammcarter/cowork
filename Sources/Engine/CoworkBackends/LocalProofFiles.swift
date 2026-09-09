import Darwin
import Foundation

public func proofFiles() -> any ProofFiles {
  LocalProofFiles()
}

struct LocalProofFiles: ProofFiles {
  func create() throws -> String {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("cowork-proof-" + UUID().uuidString).path
    guard mkdir(path, 0o700) == 0 else { throw BackendFailure.workspaceFailed }
    return path
  }

  func read(_ path: String, bytes: Int) throws -> Data? {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var status = stat()
    guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { return nil }
    guard status.st_size <= bytes else { throw BackendFailure.responseTooLarge }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    let data = try file.read(upToCount: bytes + 1) ?? Data()
    guard data.count <= bytes else { throw BackendFailure.responseTooLarge }
    return data
  }

  func remove(_ path: String) throws {
    do { try FileManager.default.removeItem(atPath: path) } catch {
      throw BackendFailure.cleanupFailed
    }
  }
}
