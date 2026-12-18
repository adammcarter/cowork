import CoworkFiles
import Darwin
import Foundation
import Testing

/// Real directories throughout: the rule is about the modes the kernel ends up
/// holding, and a double answering for `mkdir` would be checking itself.
@Suite("files.status.only-new-directories-are-created-and-they-are-private")
struct OnlyNewDirectoriesAreCreatedAndTheyArePrivateTests {
  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.every-level-created-is-owner-only
  @Test func `every level created is owner-only`() throws {
    let root = try Root()
    let deep = root.url.appending(path: "one/two/three")

    try FilePermissions.createDirectories(at: deep)

    for level in ["one", "one/two", "one/two/three"] {
      #expect(Self.mode(of: root.url.appending(path: level)) == 0o700, "\(level)")
    }
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.every-level-created-is-owner-only

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.a-directory-that-already-exists-is-left-exactly-as-it-was
  @Test func `a directory that already exists is left exactly as it was`() throws {
    let root = try Root()
    let existing = root.url.appending(path: "theirs")
    try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
    #expect(chmod(existing.path, 0o755) == 0)

    try FilePermissions.createDirectories(at: existing.appending(path: "mine"))

    // Cowork narrows nothing it did not make. A workspace somebody deliberately
    // opened up stays open; only the level cowork added is its own.
    #expect(Self.mode(of: existing) == 0o755, "somebody else's directory is untouched")
    #expect(Self.mode(of: existing.appending(path: "mine")) == 0o700)
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.a-directory-that-already-exists-is-left-exactly-as-it-was

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.creating-a-directory-that-is-already-there-is-not-an-error
  @Test func `creating a directory that is already there is not an error`() throws {
    let root = try Root()
    let path = root.url.appending(path: "twice")

    try FilePermissions.createDirectories(at: path)
    try FilePermissions.createDirectories(at: path)

    #expect(Self.mode(of: path) == 0o700)
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.creating-a-directory-that-is-already-there-is-not-an-error

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.losing-the-creation-race-is-not-an-error
  @Test func `losing the creation race is not an error`() async throws {
    let root = try Root()
    let contested = root.url.appending(path: "contested/deep")

    // Several creators at once, as two cowork processes starting together are.
    // Whoever loses finds the directory already there, and that is a normal
    // outcome rather than a failure: callers validate what they rely on.
    await withTaskGroup(of: Bool.self) { group in
      for _ in 0 ..< 8 {
        group.addTask {
          (try? FilePermissions.createDirectories(at: contested)) != nil
        }
      }
      for await made in group {
        #expect(made, "a creator that lost the race still reports success")
      }
    }

    #expect(Self.mode(of: contested) == 0o700)
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.losing-the-creation-race-is-not-an-error

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.the-umask-is-the-same-afterwards-as-before
  @Test func `the umask is the same afterwards as before`() throws {
    let root = try Root()
    let before = umask(0o022)
    umask(before)

    try FilePermissions.createDirectories(at: root.url.appending(path: "a/b/c"))

    let after = umask(0o022)
    umask(after)
    // 0700 is set explicitly rather than by leaning on the process umask, so a
    // caller's own file creation is not quietly altered by cowork having run.
    #expect(after == before)
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.the-umask-is-the-same-afterwards-as-before

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.a-single-directory-is-created-owner-only
  @Test func `a single directory is created owner-only`() throws {
    let root = try Root()
    let one = root.url.appending(path: "single")

    try FilePermissions.createDirectory(at: one)

    #expect(Self.mode(of: one) == 0o700)
  }

  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.a-single-directory-is-created-owner-only

  // @use-case:files.status.only-new-directories-are-created-and-they-are-private#unit-tests.creating-one-that-exists-reports-the-collision
  @Test func `creating one that exists reports the collision`() throws {
    let root = try Root()
    let one = root.url.appending(path: "single")
    try FilePermissions.createDirectory(at: one)

    // The plural form tolerates this; the singular one states it, so a caller
    // that needs to know it was first can find out.
    #expect(throws: CocoaError.self) {
      try FilePermissions.createDirectory(at: one)
    }
  }
  // @use-case:end files.status.only-new-directories-are-created-and-they-are-private#unit-tests.creating-one-that-exists-reports-the-collision
}

// MARK: - Helpers

private extension OnlyNewDirectoriesAreCreatedAndTheyArePrivateTests {
  struct Root: ~Copyable {
    let url: URL

    init() throws {
      url = URL(filePath: NSTemporaryDirectory())
        .appending(path: "cowork-status-\(UInt64.random(in: 0 ..< .max))")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
      try? FileManager.default.removeItem(at: url)
    }
  }

  static func mode(of url: URL) -> mode_t {
    var status = stat()
    guard lstat(url.path, &status) == 0 else { return 0 }
    return status.st_mode & 0o7777
  }
}
