import CoworkFiles
import Darwin
import Foundation
import Testing

struct DirectoryIdentityTests {
  @Test
  func `the same directory is present and a replacement is not`() throws {
    let path = try Self.makeDirectory()
    let identity = try Self.identity(of: path)

    #expect(identity.isPresent)

    try FileManager.default.removeItem(atPath: path)
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    let replacement = try Self.identity(of: path)
    #expect(replacement == identity || !identity.isPresent)

    try FileManager.default.removeItem(atPath: path)
    #expect(!identity.isPresent)
  }

  @Test
  func `a file or a symlink at the path is not the directory`() throws {
    let path = try Self.makeDirectory()
    let identity = try Self.identity(of: path)
    let link = path + "-link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
    defer {
      try? FileManager.default.removeItem(atPath: link)
      try? FileManager.default.removeItem(atPath: path)
    }

    let viaLink = DirectoryIdentity(
      path: link,
      device: identity.device,
      inode: identity.inode,
    )
    #expect(!viaLink.isPresent)

    let wrongInode = DirectoryIdentity(
      path: path,
      device: identity.device,
      inode: identity.inode &+ 1,
    )
    #expect(!wrongInode.isPresent)
  }
}

private extension DirectoryIdentityTests {
  static func makeDirectory() throws -> String {
    let path = NSTemporaryDirectory() + "directory-identity-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    return path
  }

  static func identity(of path: String) throws -> DirectoryIdentity {
    var status = stat()
    try #require(lstat(path, &status) == 0)
    return DirectoryIdentity(
      path: path,
      device: UInt64(status.st_dev),
      inode: UInt64(status.st_ino),
    )
  }
}
