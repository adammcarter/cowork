import CoworkBackends
import Foundation

public actor FakeProofFiles: ProofFiles {
  public private(set) var made: [String] = []
  public private(set) var removed: [String] = []
  private var content: [String: Data] = [:]
  private let failCreate: Bool
  private let failRemove: Bool
  public init(failCreate: Bool = false, failRemove: Bool = false) {
    self.failCreate = failCreate
    self.failRemove = failRemove
  }

  public func create() throws -> String {
    if failCreate {
      throw BackendFailure.workspaceFailed
    }
    let path = "/private/proof-" + UUID().uuidString
    made.append(path)
    return path
  }

  public func read(_ path: String, bytes: Int) throws -> Data? {
    guard let data = content[path] else { return nil }
    if data.count > bytes {
      throw BackendFailure.responseTooLarge
    }
    return data
  }

  public func remove(_ path: String) throws {
    if failRemove {
      throw BackendFailure.cleanupFailed
    }
    removed.append(path)
  }

  public func write(task: String, correct: Bool = true) {
    let lines = task.components(separatedBy: "\n")
    guard let path = lines.first(where: { $0.hasPrefix("hands-file: ") }),
          let nonce = lines.first(where: { $0.hasPrefix("hands-nonce: ") }) else { return }
    content[String(path.dropFirst(12))] =
      Data((correct ? String(nonce.dropFirst(13)) + "\n" : "wrong").utf8)
  }
}
