import CoworkConfig
import CoworkDaemon
import CoworkTools
import Foundation

enum BinaryRoles {
  /// The session's roles, each refused file said on stderr as it was read.
  static func read(from daemon: any DaemonCalling) async throws -> [RoleTemplate] {
    let snapshot = try await snapshot(from: daemon)
    for warning in snapshot.warnings {
      FileHandle.standardError.write(Data((warning + "\n").utf8))
    }
    return snapshot.roles
  }

  /// The session's roles and the warnings of the files refused, unsaid.
  static func snapshot(from daemon: any DaemonCalling) async throws -> RoleSnapshot {
    guard case let .sessionRoles(snapshot) = try await daemon
      .call(.sessionRoles(request: UUID().uuidString))
    else {
      throw BinaryFailure(message: "cowork: session roles unavailable", status: 78)
    }
    return snapshot
  }
}
