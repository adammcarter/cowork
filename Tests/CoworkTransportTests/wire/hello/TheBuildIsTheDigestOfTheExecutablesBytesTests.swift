import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Every development build of a release carries the same version string, so a
/// version comparison would let a freshly installed binary attach to a daemon
/// running the code it just replaced. The digest of the bytes cannot: two
/// builds that differ at all have different names.
@Suite("wire.hello.the-build-is-the-digest-of-the-executables-bytes")
struct TheBuildIsTheDigestOfTheExecutablesBytesTests {
  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.two-builds-differing-by-one-byte-have-different-names
  @Test func `two builds differing by one byte have different names`() throws {
    let root = try TemporaryRoot()
    let one = try wrote(Data(repeating: 7, count: 4096), in: root, as: "one")
    var changed = Data(repeating: 7, count: 4096)
    changed[2048] = 8
    let other = try wrote(changed, in: root, as: "other")
    let digest = ExecutableDigest()

    #expect(digest.build(of: one) != digest.build(of: other))
  }

  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.two-builds-differing-by-one-byte-have-different-names

  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.the-same-bytes-always-have-the-same-name
  @Test func `the same bytes always have the same name`() throws {
    let root = try TemporaryRoot()
    let same = Data("identical bytes".utf8)
    let one = try wrote(same, in: root, as: "one")
    let other = try wrote(same, in: root, as: "other")
    let digest = ExecutableDigest()

    #expect(digest.build(of: one) == digest.build(of: other))
    #expect(digest.build(of: one) == digest.build(of: one), "and reading it twice says the same")
  }

  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.the-same-bytes-always-have-the-same-name

  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.nothing-about-a-version-string-can-make-two-builds-look-alike
  @Test func `nothing about a version string can make two builds look alike`() throws {
    let root = try TemporaryRoot()
    // Same version, different code: the exact case a version comparison misses.
    let released = try wrote(Data("version 2.1.0\nthe old code".utf8), in: root, as: "released")
    let installed = try wrote(Data("version 2.1.0\nthe new code".utf8), in: root, as: "installed")
    let digest = ExecutableDigest()

    #expect(digest.build(of: released) != digest.build(of: installed))
  }

  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.nothing-about-a-version-string-can-make-two-builds-look-alike

  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.whatever-its-size-a-file-has-a-name
  @Test(arguments: [
    ("a file of no bytes at all", 0),
    ("one byte", 1),
    ("several megabytes, read a chunk at a time", 5 * 1024 * 1024),
  ]) func `whatever its size, a file has a name`(_ what: String, bytes: Int) throws {
    let root = try TemporaryRoot()
    let path = try wrote(Data(repeating: 3, count: bytes), in: root, as: "sized")

    let named = ExecutableDigest().build(of: path)

    #expect(named != ExecutableDigest.unknown, "\(what)")
    #expect(named.count == 64, "a sha256, spelled in hex")
  }

  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.whatever-its-size-a-file-has-a-name

  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.a-file-that-cannot-be-read-names-itself-unknown
  @Test(arguments: [
    ("a path that does not exist", "/nowhere/at/all/cowork"),
    ("a path that is a directory", "/tmp"),
  ]) func `a file that cannot be read names itself unknown`(_ what: String, path: String) {
    #expect(ExecutableDigest().build(of: path) == ExecutableDigest.unknown, "\(what)")
  }

  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.a-file-that-cannot-be-read-names-itself-unknown

  // @use-case:wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.unknown-matches-no-real-build-so-it-retires-nothing
  @Test func `unknown matches no real build, so it retires nothing`() throws {
    let root = try TemporaryRoot()
    let real = try wrote(Data("a real binary".utf8), in: root, as: "cowork")

    #expect(ExecutableDigest().build(of: real) != ExecutableDigest.unknown)
  }
  // @use-case:end wire.hello.the-build-is-the-digest-of-the-executables-bytes#unit-tests.unknown-matches-no-real-build-so-it-retires-nothing
}

// MARK: - Helpers

private extension TheBuildIsTheDigestOfTheExecutablesBytesTests {
  func wrote(_ bytes: Data, in root: TemporaryRoot, as name: String) throws -> String {
    let path = root.url.appending(path: name).path(percentEncoded: false)
    try bytes.write(to: URL(filePath: path))
    return path
  }
}
