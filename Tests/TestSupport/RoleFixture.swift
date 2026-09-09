import Foundation

public enum RoleFixture {
  public static func write(
    _ name: String,
    in directory: URL,
    mode: Int = 0o644,
    file: String? = nil,
  ) throws -> URL {
    let path = directory.appending(path: (file ?? name) + ".role")
    try "name = \"\(name)\"\ndescription = \"Role\"\n---\nWork".write(
      to: path, atomically: true, encoding: .utf8,
    )
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path.path)
    return path
  }
}
