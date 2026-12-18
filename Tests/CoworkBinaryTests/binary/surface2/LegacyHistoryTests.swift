import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("binary.surface2.legacy-history")
struct LegacyHistoryTests {
  // @use-case:binary.surface2.legacy-history#unit-tests.repeated-public-surface
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await BinaryIdentityJourney.run("history")
      #expect(result.contains("binary-identity history: green"), "\(result)")
    }
  }

  // @use-case:end binary.surface2.legacy-history#unit-tests.repeated-public-surface

  // @use-case:binary.surface2.legacy-history#unit-tests.public-surface
  @Test func `public surface`() async throws {
    let result = try await BinaryIdentityJourney.run("history")
    #expect(result.contains("binary-identity history: green"), "\(result)")
  }

  // @use-case:end binary.surface2.legacy-history#unit-tests.public-surface

  // @use-case:binary.surface2.legacy-history#unit-tests.actual-legacy-bytes
  @Test func `actual legacy bytes`() async throws {
    let fixture = try LegacyRecordsFixture()
    _ = try LegacyOutputFixture.write(fixture)
    let reader: any LegacyOutputReading = FileLegacyOutputReader(root: fixture.root.url)
    let id = try #require(DispatchID(LegacyRecordsFixture.id))
    #expect(try await reader.read(.stdout, of: id) == Data([0, 255, 10]))
    #expect(try await reader.read(.stderr, of: id) == Data([65]))
    let record = try #require(await FileLegacyRecordReader(root: fixture.root.url).read(id))
    #expect(record.completion == nil)
  }

  // @use-case:end binary.surface2.legacy-history#unit-tests.actual-legacy-bytes

  // @use-case:binary.surface2.legacy-history#unit-tests.invalid-extents
  @Test(arguments: [-1, Int.max])
  func `invalid extents`(_ offset: Int) async throws {
    let fixture = try LegacyRecordsFixture()
    _ = try LegacyOutputFixture.write(fixture, offset: offset)
    let reader: any LegacyOutputReading = FileLegacyOutputReader(root: fixture.root.url)
    let id = try #require(DispatchID(LegacyRecordsFixture.id))
    await #expect(throws: (any Error).self) { try await reader.read(.stdout, of: id) }
  }

  // @use-case:end binary.surface2.legacy-history#unit-tests.invalid-extents

  // @use-case:binary.surface2.legacy-history#unit-tests.symlink-generation-refused
  @Test func `symlink generation refused`() async throws {
    let fixture = try LegacyRecordsFixture()
    let file = try LegacyOutputFixture.write(fixture)
    let saved = file.deletingLastPathComponent().appending(path: "saved")
    try FileManager.default.moveItem(at: file, to: saved)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: saved)
    let reader: any LegacyOutputReading = FileLegacyOutputReader(root: fixture.root.url)
    let id = try #require(DispatchID(LegacyRecordsFixture.id))
    await #expect(throws: (any Error).self) { try await reader.read(.stdout, of: id) }
  }
  // @use-case:end binary.surface2.legacy-history#unit-tests.symlink-generation-refused
}
