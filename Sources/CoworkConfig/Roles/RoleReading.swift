import Foundation

public protocol RoleReading: Sendable {
  func read(directory: String, project: Bool) -> RoleSnapshot
}

public extension RoleReading {
  /// Resolve roles against the configuration accepted for this session.
  func read(
    configuration: any ConfigurationDescribing,
    configurationPath: String,
    workingDirectory: String,
  ) -> RoleSnapshot {
    let global = read(
      directory: (configurationPath as NSString).deletingLastPathComponent + "/roles",
      project: false,
    )
    let root = URL(filePath: workingDirectory).resolvingSymlinksInPath().path
    guard configuration.roleProjects.contains(where: {
      URL(filePath: ($0 as NSString).expandingTildeInPath).resolvingSymlinksInPath().path == root
    }) else { return global }
    let project = read(directory: root + "/.cowork/roles", project: true)
    return RoleSnapshot(
      roles: global.roles + project.roles,
      warnings: global.warnings + project.warnings,
    )
  }
}
