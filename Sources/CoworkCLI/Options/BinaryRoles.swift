import CoworkConfig
import CoworkDaemon
import CoworkTools
import Foundation

enum BinaryRoles {
  static func read(from daemon: any DaemonCalling) async throws -> [RoleTemplate] {
    guard case let .sessionRoles(snapshot) = try await daemon
      .call(.sessionRoles(request: UUID().uuidString))
    else {
      throw BinaryFailure(message: "cowork: session roles unavailable", status: 78)
    }
    for warning in snapshot.warnings {
      FileHandle.standardError.write(Data((warning + "\n").utf8))
    }
    return snapshot.roles
  }
}
