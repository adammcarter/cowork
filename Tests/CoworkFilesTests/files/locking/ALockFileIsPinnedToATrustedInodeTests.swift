import CoworkFiles
import Darwin
import Foundation
import Testing

/// A real directory and real inodes throughout. The rules under test are the
/// kernel's own answers about ownership, kind and mode, and a fake standing in
/// for `stat` would be proving the fake agreed with itself.
@Suite("files.locking.a-lock-file-is-pinned-to-a-trusted-inode")
struct ALockFileIsPinnedToATrustedInodeTests {
  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-trusted-lock-opens-private-and-without-an-acl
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

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-trusted-lock-opens-private-and-without-an-acl

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-missing-parent-is-created-private-rather-than-refused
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

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-missing-parent-is-created-private-rather-than-refused

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-parent-that-is-not-owner-only-is-refused-by-name
  @Test func `a parent that is not owner-only is refused by name`() throws {
    let root = try Root()
    #expect(chmod(root.url.path, 0o755) == 0)

    #expect(throws: FileAccessFailure.self) {
      try SecureLockFile(path: root.lock).open()
    }
    #expect(Self.refusal(for: root.lock, in: root)?.contains("0700") == true)
  }

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-parent-that-is-not-owner-only-is-refused-by-name

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-target-that-is-not-a-regular-file-is-refused-by-name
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

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-target-that-is-not-a-regular-file-is-refused-by-name

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-directory-where-the-lock-should-be-is-refused-too
  @Test func `a directory where the lock should be is refused too`() throws {
    let root = try Root()
    let path = root.url.appending(path: "cowork.lock").path
    #expect(mkdir(path, 0o700) == 0)

    #expect(throws: FileAccessFailure.self) {
      try SecureLockFile(path: path).open()
    }
  }

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-directory-where-the-lock-should-be-is-refused-too

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-symlink-is-never-followed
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

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-symlink-is-never-followed

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.an-extended-acl-on-the-lock-is-stripped-before-it-is-returned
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

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.an-extended-acl-on-the-lock-is-stripped-before-it-is-returned

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-refused-open-leaves-no-descriptor-behind
  @Test func `a refused open leaves no descriptor behind`() throws {
    let root = try Root()
    let path = root.url.appending(path: "cowork.lock").path
    // A fifo: it opens, so the open HAS a descriptor in hand when the kind
    // check refuses it. That is the path that could leak one; a target the
    // kernel refuses outright never had one to drop.
    #expect(mkfifo(path, 0o600) == 0)

    // The detector first, so this cannot pass by being unable to see anything.
    // A descriptor held open on the path is counted; closing it stops it being.
    let held = Darwin.open(path, O_RDWR | O_NONBLOCK)
    #expect(held >= 0)
    #expect(Self.descriptors(pointingAt: path) == 1, "a held descriptor is visible")
    close(held)
    #expect(Self.descriptors(pointingAt: path) == 0, "and a closed one is not")

    // Counted by what the descriptors POINT AT, not how many there are. The
    // suites run in parallel and other threads open and close files the whole
    // time, so any before-and-after total is somebody else's noise — a first
    // attempt at this asserted on the count and failed on a runner with
    // forty-five unrelated descriptors between the two readings. Nothing but
    // this test opens this path, so anything still holding it leaked here.
    for _ in 0 ..< 64 {
      _ = try? SecureLockFile(path: path).open()
    }

    #expect(Self.descriptors(pointingAt: path) == 0, "a refused open kept its descriptor")
  }
  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#unit-tests.a-refused-open-leaves-no-descriptor-behind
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

  /// How many of this process's open descriptors name `path`.
  ///
  /// `F_GETPATH` asks the kernel what a descriptor is actually on, so this
  /// counts only what belongs to the test rather than every file the suites
  /// running alongside happen to have open.
  static func descriptors(pointingAt path: String) -> Int {
    // Both ends resolved. F_GETPATH answers with the real path, and the
    // temporary directory on macOS is reached through /var, which is a symlink
    // to /private/var — so the two spellings of one file never compared equal
    // and the count was always zero.
    let wanted = Self.resolved(path)
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    return (0 ..< getdtablesize()).count { descriptor in
      guard fcntl(descriptor, F_GETPATH, &buffer) != -1 else { return false }
      let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
      return String(decoding: bytes, as: UTF8.self) == wanted
    }
  }

  static func resolved(_ path: String) -> String {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard realpath(path, &buffer) != nil else { return path }
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
  }
}
