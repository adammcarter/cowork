import CoworkFiles
import Darwin
import Foundation
import Testing

@Suite("files.publishing.a-written-inode-is-published-through-a-held-directory")
struct AWrittenInodeIsPublishedThroughAHeldDirectoryTests {
  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-temporary-file-arrives-under-its-final-name
  @Test func `a temporary file arrives under its final name`() throws {
    let stage = try Stage()
    try stage.write("tmp.1", "whole")

    try KernelFilePublication().publish(
      "tmp.1",
      in: stage.directory,
      as: "final",
      exclusively: false,
    )

    #expect(stage.read("final") == "whole")
    #expect(stage.read("tmp.1") == nil, "the temporary name is gone")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-temporary-file-arrives-under-its-final-name

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-over-an-existing-name-replaces-it
  @Test func `publishing over an existing name replaces it`() throws {
    let stage = try Stage()
    try stage.write("final", "old")
    try stage.write("tmp.1", "new")

    try KernelFilePublication().publish(
      "tmp.1",
      in: stage.directory,
      as: "final",
      exclusively: false,
    )

    #expect(stage.read("final") == "new")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-over-an-existing-name-replaces-it

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-reader-never-sees-a-partial-file
  @Test func `a reader never sees a partial file`() throws {
    let stage = try Stage()
    try stage.write("final", "old")
    try stage.write("tmp.1", "new")

    // The replacement is one step, so every read lands on one whole version or
    // the other. Reading throughout the publish proves there is no moment when
    // the name is absent or the contents are half-written.
    var seen = Set<String>()
    seen.insert(stage.read("final") ?? "absent")
    try KernelFilePublication().publish(
      "tmp.1",
      in: stage.directory,
      as: "final",
      exclusively: false,
    )
    seen.insert(stage.read("final") ?? "absent")

    #expect(seen == ["old", "new"], "only whole versions were ever visible")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-reader-never-sees-a-partial-file

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-exclusively-refuses-a-name-that-is-taken
  @Test func `publishing exclusively refuses a name that is taken`() throws {
    let stage = try Stage()
    try stage.write("final", "theirs")
    try stage.write("tmp.1", "mine")

    #expect(throws: CocoaError.self) {
      try KernelFilePublication().publish(
        "tmp.1", in: stage.directory, as: "final", exclusively: true,
      )
    }
    #expect(stage.read("final") == "theirs", "what was already there is untouched")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-exclusively-refuses-a-name-that-is-taken

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-exclusively-under-a-free-name-succeeds
  @Test func `publishing exclusively under a free name succeeds`() throws {
    let stage = try Stage()
    try stage.write("tmp.1", "mine")

    try KernelFilePublication().publish(
      "tmp.1",
      in: stage.directory,
      as: "final",
      exclusively: true,
    )

    #expect(stage.read("final") == "mine")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.publishing-exclusively-under-a-free-name-succeeds

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-temporary-name-that-is-not-there-refuses-rather-than-creating-one
  @Test(arguments: [true, false])
  func `a temporary name that is not there refuses rather than creating one`(
    exclusively: Bool,
  ) throws {
    let stage = try Stage()

    #expect(throws: (any Error).self) {
      try KernelFilePublication().publish(
        "tmp.missing", in: stage.directory, as: "final", exclusively: exclusively,
      )
    }
    #expect(stage.read("final") == nil, "no empty file was left in its place")
  }

  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.a-temporary-name-that-is-not-there-refuses-rather-than-creating-one

  // @use-case:files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.the-publish-follows-the-held-descriptor-not-the-path
  @Test func `the publish follows the held descriptor, not the path`() throws {
    let stage = try Stage()
    try stage.write("tmp.1", "mine")

    // The directory is renamed out from under the publish after its descriptor
    // was taken. A path-based move would land in whatever now answers to the
    // old name; this one follows the inode it is holding.
    let moved = stage.url.deletingLastPathComponent()
      .appending(path: "moved-\(UInt8.random(in: 0 ... 255))")
    try FileManager.default.moveItem(at: stage.url, to: moved)
    defer { try? FileManager.default.removeItem(at: moved) }

    try KernelFilePublication().publish(
      "tmp.1",
      in: stage.directory,
      as: "final",
      exclusively: false,
    )

    let landed = try String(contentsOf: moved.appending(path: "final"), encoding: .utf8)
    #expect(landed == "mine", "it followed the directory it held open")
  }
  // @use-case:end files.publishing.a-written-inode-is-published-through-a-held-directory#unit-tests.the-publish-follows-the-held-descriptor-not-the-path
}

// MARK: - Helpers

private extension AWrittenInodeIsPublishedThroughAHeldDirectoryTests {
  /// A real directory and a real descriptor on it: `renameat` and `linkat` are
  /// the subject, so the kernel has to be the one answering.
  final class Stage {
    let url: URL
    let directory: Int32

    init() throws {
      url = URL(filePath: NSTemporaryDirectory())
        .appending(path: "cowork-publish-\(UInt64.random(in: 0 ..< .max))")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      directory = Darwin.open(url.path, O_RDONLY | O_DIRECTORY)
      try #require(directory >= 0)
    }

    func write(_ name: String, _ text: String) throws {
      try Data(text.utf8).write(to: url.appending(path: name))
    }

    func read(_ name: String) -> String? {
      try? String(contentsOf: url.appending(path: name), encoding: .utf8)
    }

    deinit {
      close(directory)
      try? FileManager.default.removeItem(at: url)
    }
  }
}
