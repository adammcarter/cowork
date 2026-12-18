import CoworkFiles
import Darwin
import Foundation
import Testing

/// Darwin answers two different ways about an inode with no ACL — ENOENT for
/// one that never had an entry, EINVAL at the end of an empty one — and both
/// mean the same thing. Only the real filesystem produces that pair, so these
/// run against real inodes.
@Suite("files.status.an-extended-acl-is-detected-and-stripped")
struct AnExtendedACLIsDetectedAndStrippedTests {
  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-file-that-never-had-an-acl-reports-none
  @Test func `a file that never had an ACL reports none`() throws {
    let file = try TemporaryFile()

    // ENOENT rather than a failure: an inode with no extended ACL is the
    // ordinary case, not an error to report upward.
    #expect(try FilePermissions.hasACL(file.descriptor) == false)
  }

  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-file-that-never-had-an-acl-reports-none

  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.an-acl-is-seen-and-is-gone-once-stripped
  @Test func `an ACL is seen, and is gone once stripped`() throws {
    let file = try TemporaryFile()
    try #require(Self.grantEveryone(at: file.path), "the platform allowed an ACL to be set")

    #expect(try FilePermissions.hasACL(file.descriptor) == true)

    try FilePermissions.stripACL(file.descriptor)

    #expect(try FilePermissions.hasACL(file.descriptor) == false)
  }

  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.an-acl-is-seen-and-is-gone-once-stripped

  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.an-acl-with-no-entries-is-not-an-acl
  @Test func `an ACL with no entries is not an ACL`() throws {
    let file = try TemporaryFile()

    // An empty ACL is what stripping leaves behind. Darwin reports EINVAL at
    // the end of one, and reading that as a fault would make every stripped
    // file look broken from then on.
    try FilePermissions.stripACL(file.descriptor)

    #expect(try FilePermissions.hasACL(file.descriptor) == false)
  }

  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.an-acl-with-no-entries-is-not-an-acl

  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.stripping-twice-is-not-an-error
  @Test func `stripping twice is not an error`() throws {
    let file = try TemporaryFile()

    try FilePermissions.stripACL(file.descriptor)
    try FilePermissions.stripACL(file.descriptor)

    #expect(try FilePermissions.hasACL(file.descriptor) == false)
  }

  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.stripping-twice-is-not-an-error

  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-directory-is-stripped-like-a-file
  @Test func `a directory is stripped like a file`() throws {
    let root = try TemporaryDirectory()
    let descriptor = Darwin.open(root.url.path, O_RDONLY | O_DIRECTORY)
    try #require(descriptor >= 0)
    defer { close(descriptor) }

    try FilePermissions.stripACL(descriptor)

    #expect(try FilePermissions.hasACL(descriptor) == false)
  }

  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-directory-is-stripped-like-a-file

  // @use-case:files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-path-with-no-acl-is-stripped-by-name-without-complaint
  @Test func `a path with no ACL is stripped by name without complaint`() throws {
    let file = try TemporaryFile()

    // The by-path form exists for sockets, which cannot be opened as files.
    // Their already-private parent is what protects the operation.
    try FilePermissions.stripACL(at: file.path)

    #expect(try FilePermissions.hasACL(file.descriptor) == false)
  }
  // @use-case:end files.status.an-extended-acl-is-detected-and-stripped#unit-tests.a-path-with-no-acl-is-stripped-by-name-without-complaint
}

// MARK: - Helpers

private extension AnExtendedACLIsDetectedAndStrippedTests {
  final class TemporaryFile {
    let path: String
    let descriptor: Int32

    init() throws {
      path = NSTemporaryDirectory() + "/cowork-acl-\(UInt64.random(in: 0 ..< .max))"
      descriptor = Darwin.open(path, O_CREAT | O_RDWR, 0o600)
      try #require(descriptor >= 0)
    }

    deinit {
      close(descriptor)
      unlink(path)
    }
  }

  struct TemporaryDirectory: ~Copyable {
    let url: URL

    init() throws {
      url = URL(filePath: NSTemporaryDirectory())
        .appending(path: "cowork-acl-dir-\(UInt64.random(in: 0 ..< .max))")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// Puts a real extended ACL on the file, through the same interface the
  /// product reads. Returns false where the platform declines, so the one case
  /// that depends on it can require rather than assume.
  static func grantEveryone(at path: String) -> Bool {
    guard let acl = acl_init(1) else { return false }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t?
    var list: acl_t? = acl
    guard acl_create_entry(&list, &entry) == 0, let entry else { return false }
    var permissions: acl_permset_t?
    guard acl_get_permset(entry, &permissions) == 0, let permissions else { return false }
    guard acl_add_perm(permissions, ACL_READ_DATA) == 0 else { return false }
    guard acl_set_tag_type(entry, ACL_EXTENDED_ALLOW) == 0 else { return false }
    var identity = geteuid()
    guard acl_set_qualifier(entry, &identity) == 0 else { return false }
    return acl_set_file(path, ACL_TYPE_EXTENDED, list) == 0
  }
}
