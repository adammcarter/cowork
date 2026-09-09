import CoworkConfig
import CoworkDaemon
import CoworkTransport
import Foundation

enum BinaryRoles {
  static func read(_ hello: SessionHello) throws -> [RoleTemplate] {
    let configuration = try ConfigurationFile(at: hello.configurationPath).read()
    let reader: any RoleReading = RoleFiles()
    let global = reader.read(
      directory: (hello.configurationPath as NSString).deletingLastPathComponent + "/roles",
      project: false,
    )
    var roles = global.roles
    var warnings = global.warnings
    let root = URL(filePath: hello.workingDirectory).resolvingSymlinksInPath().path
    if configuration.roleProjects
      .contains(where: {
        URL(filePath: ($0 as NSString).expandingTildeInPath).resolvingSymlinksInPath().path == root
      })
    {
      let project = reader.read(directory: root + "/.cowork/roles", project: true)
      roles += project.roles
      warnings += project.warnings
    }
    for warning in warnings {
      FileHandle.standardError.write(Data((warning + "\n").utf8))
    }
    return roles
  }
}
