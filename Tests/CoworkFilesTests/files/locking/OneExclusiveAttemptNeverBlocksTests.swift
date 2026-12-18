import CoworkFiles
import Darwin
import Foundation
import Testing

@Suite("files.locking.one-exclusive-attempt-never-blocks")
struct OneExclusiveAttemptNeverBlocksTests {
  // @use-case:files.locking.one-exclusive-attempt-never-blocks#unit-tests.a-free-lock-is-claimed-and-reports-nothing
  @Test func `a free lock is claimed and reports nothing`() throws {
    let file = try TemporaryFile()

    #expect(KernelLockAttempt().exclusive(file.descriptor) == nil)
  }

  // @use-case:end files.locking.one-exclusive-attempt-never-blocks#unit-tests.a-free-lock-is-claimed-and-reports-nothing

  // @use-case:files.locking.one-exclusive-attempt-never-blocks#unit-tests.a-held-lock-reports-the-kernel-s-errno-instead-of-waiting
  @Test func `a held lock reports the kernel's errno instead of waiting`() throws {
    let file = try TemporaryFile()
    #expect(KernelLockAttempt().exclusive(file.descriptor) == nil)

    // A second descriptor on the same inode: a different open file, so flock
    // treats it as the competing process it stands in for.
    let competitor = try TemporaryFile(reopening: file.path)

    let started = ContinuousClock.now
    let errno = KernelLockAttempt().exclusive(competitor.descriptor)
    let took = ContinuousClock.now - started

    #expect(errno == EWOULDBLOCK)
    // The claim is nonblocking, so this is an answer rather than a wait. The
    // bound is loose on purpose: it only has to exclude "waited for the holder
    // to let go", which never ends here because nothing ever releases it.
    #expect(took < .seconds(1), "a refused claim answered in \(took)")
  }

  // @use-case:end files.locking.one-exclusive-attempt-never-blocks#unit-tests.a-held-lock-reports-the-kernel-s-errno-instead-of-waiting

  // @use-case:files.locking.one-exclusive-attempt-never-blocks#unit-tests.the-lock-is-released-when-its-descriptor-closes
  @Test func `the lock is released when its descriptor closes`() throws {
    let file = try TemporaryFile()
    #expect(KernelLockAttempt().exclusive(file.descriptor) == nil)
    let path = file.path
    file.release()

    let next = try TemporaryFile(reopening: path)
    #expect(KernelLockAttempt().exclusive(next.descriptor) == nil, "the successor claims it")
  }
  // @use-case:end files.locking.one-exclusive-attempt-never-blocks#unit-tests.the-lock-is-released-when-its-descriptor-closes
}

// MARK: - Helpers

private extension OneExclusiveAttemptNeverBlocksTests {
  /// A real file and a real descriptor: flock is the subject here, and a fake
  /// answering for it would prove nothing about the kernel's own bookkeeping.
  final class TemporaryFile {
    let path: String
    private(set) var descriptor: Int32

    init() throws {
      path = NSTemporaryDirectory() + "/cowork-flock-\(UInt64.random(in: 0 ..< .max))"
      descriptor = Darwin.open(path, O_CREAT | O_RDWR, 0o600)
      try #require(descriptor >= 0)
    }

    init(reopening existing: String) throws {
      path = existing
      descriptor = Darwin.open(existing, O_RDWR)
      try #require(descriptor >= 0)
    }

    func release() {
      guard descriptor >= 0 else { return }
      close(descriptor)
      descriptor = -1
    }

    deinit {
      if descriptor >= 0 {
        close(descriptor)
      }
      unlink(path)
    }
  }
}
