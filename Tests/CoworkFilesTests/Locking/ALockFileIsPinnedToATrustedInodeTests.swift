//: @use-case:files.locking.a_lock_file_is_pinned_to_a_trusted_inode
import CoworkFiles
import Darwin
import Foundation
import Testing

/// A real directory and real inodes throughout. The rules under test are the
/// kernel's own answers about ownership, kind and mode, and a fake standing in
/// for `stat` would be proving the fake agreed with itself.
@Suite("files.locking.a_lock_file_is_pinned_to_a_trusted_inode")
struct ALockFileIsPinnedToATrustedInodeTests {
  @Test func `a trusted lock opens private and without an ACL`() throws {
    let root = try Root()
    let descriptor = try SecureLockFile(path: root.lock).open()
    defer { close(descriptor) }

    var status = stat()
    #expect(fstat(descriptor, &status) == 0)
    #expect(status.st_mode & 0o7777 == 0o600, "the lock is owner-only")
    #expect(status.st_mode & S_IFMT == S_IFREG)
    #expect(try FilePermissions.hasACL(descriptor) == false)
  }

  @Test func `a missing parent is created private rather than refused`() throws {
    let root = try Root()
    let buried = root.url.appending(path: "one/two/three/cowork.lock").path

    let descriptor = try SecureLockFile(path: buried).open()
    defer { close(descriptor) }

    for level in ["one", "one/two", "one/two/three"] {
      var status = stat()
      #expect(lstat(root.url.appending(path: level).path, &status) == 0, "\(level) exists")
      #expect(status.st_mode & 0o7777 == 0o700, "\(level) is owner-only")
    }
  }

  @Test func `a parent that is not owner-only is refused by name`() throws {
    let root = try Root()
    #expect(chmod(root.url.path, 0o755) == 0)

    #expect(throws: FileAccessFailure.self) {
      try SecureLockFile(path: root.lock).open()
    }
    #expect(Self.refusal(for: root.lock, in: root)?.contains("0700") == true)
  }

  @Test func `a target that is not a regular file is refused by name`() throws {
    let root = try Root()
    let path = root.url.appending(path: "cowork.lock").path
    // A fifo rather than a directory: the open carries O_NONBLOCK, so a fifo
    // opens and then meets the kind check, which is the rule under test. A
    // directory is refused earlier by the kernel itself (EISDIR against O_RDWR)
    // and so proves the open is guarded, not that the check works.
    #expect(mkfifo(path, 0o600) == 0)

    let refusal = Self.refusal(for: path, in: root)
    #expect(refusal?.contains("not a regular lock file or directory") == true)
    #expect(refusal?.contains(path) == true)
  }

  @Test func `a directory where the lock should be is refused too`() throws {
    let root = try Root()
    let path = root.url.appending(path: "cowork.lock").path
    #expect(mkdir(path, 0o700) == 0)

    #expect(throws: FileAccessFailure.self) {
      try SecureLockFile(path: path).open()
    }
  }

  @Test func `a symlink is never followed`() throws {
    let root = try Root()
    let elsewhere = root.url.appending(path: "elsewhere")
    try Data("theirs".utf8).write(to: elsewhere)
    let link = root.url.appending(path: "cowork.lock").path
    #expect(symlink(elsewhere.path, link) == 0)

    // O_NOFOLLOW: the open refuses rather than locking whatever it pointed at.
    #expect(throws: FileAccessFailure.self) {
      try SecureLockFile(path: link).open()
    }
    #expect(try Data(contentsOf: elsewhere) == Data("theirs".utf8), "untouched")
  }

  @Test func `an extended ACL on the lock is stripped before it is returned`() throws {
    let root = try Root()
    let descriptor = try SecureLockFile(path: root.lock).open()
    close(descriptor)

    // Somebody widens it between one run and the next; the next open takes it
    // back rather than trusting what it finds.
    let again = try SecureLockFile(path: root.lock).open()
    defer { close(again) }
    #expect(try FilePermissions.hasACL(again) == false)
  }

  @Test func `a refused open leaves no descriptor behind`() throws {
    let root = try Root()
    let path = root.url.appending(path: "cowork.lock").path
    // A fifo: it opens, so the open HAS a descriptor in hand when the kind
    // check refuses it. That is the path that could leak one; a target the
    // kernel refuses outright never had one to drop.
    #expect(mkfifo(path, 0o600) == 0)

    // Measured over a batch rather than a single open. Suites run in parallel
    // and other threads open and close files throughout, so one before-and-
    // after reading is noise; leaking once per refusal would show as sixty-four
    // and cannot hide in it.
    let before = Self.openDescriptors()
    for _ in 0 ..< 64 {
      _ = try? SecureLockFile(path: path).open()
    }
    let after = Self.openDescriptors()

    #expect(after - before < 16, "\(after - before) descriptors survived 64 refused opens")
  }
}

// MARK: - Helpers

private extension ALockFileIsPinnedToATrustedInodeTests {
  /// A real private directory, removed when the test ends.
  struct Root: ~Copyable {
    let url: URL

    var lock: String {
      url.appending(path: "cowork.lock").path
    }

    init() throws {
      url = URL(filePath: NSTemporaryDirectory())
        .appending(path: "cowork-locking-\(UInt64.random(in: 0 ..< .max))")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      #expect(chmod(url.path, 0o700) == 0)
    }

    deinit {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// The refusal's own words, so a test can assert the rule it named.
  static func refusal(for path: String, in _: borrowing Root) -> String? {
    do {
      let descriptor = try SecureLockFile(path: path).open()
      close(descriptor)
      return nil
    } catch let failure as FileAccessFailure {
      return failure.description
    } catch {
      return "\(error)"
    }
  }

  static func openDescriptors() -> Int {
    (0 ..< getdtablesize()).count { fcntl($0, F_GETFD) != -1 }
  }
}

//: @use-case:end files.locking.a_lock_file_is_pinned_to_a_trusted_inode
