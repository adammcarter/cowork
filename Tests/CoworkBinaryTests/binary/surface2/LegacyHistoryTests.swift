import ArgumentParser
import CoworkCLI
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkTransport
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

  // @use-case:binary.surface2.legacy-history#unit-tests.a-refusal-is-said-by-its-word
  @Test
  func `an unreadable record is said by its word, its detail escaped, and history exits 74`(
  ) async throws {
    let temporary = try TemporaryRoot()
    let root = try Self.hostileRoot(in: temporary)
    let command = try HistoryCommand.parse(["--records", root.path])

    let lines = try await command.lines()
    let status = await Self.status(of: command)

    let line = try #require(lines.first { $0.contains("refusal") }, "\(lines)")
    let refusal = try #require(
      JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String],
    )
    #expect(refusal["refusal"] == "unreadable")
    #expect(refusal["id"] == LegacyRecordsFixture.id)
    let detail = try #require(refusal["detail"])
    #expect(detail.contains(#"\u{1B}[31m"#) && detail.contains(#"\u{202E}"#))
    #expect(detail.contains(#"\u{A}"#))
    #expect(!line.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" })
    #expect(status == 74)
  }

  // @use-case:end binary.surface2.legacy-history#unit-tests.a-refusal-is-said-by-its-word

  // @use-case:binary.surface2.legacy-history#unit-tests.a-failure-ends-a-command-in-one-line
  @Test(arguments: [
    (RecordStoreFailure.unreadable(nil, Self.hostileDetail), 74),
    (SocketRefusal.pathTooLongForASocket(Self.hostileDetail, ceiling: 104), 74),
    (ConfigurationFault(path: Self.hostileDetail, reason: "will not load"), 78),
    (CocoaError(.fileReadCorruptFile), 70),
  ] as [(any Error, Int32)])
  func `a failure that ends a command is one escaped line with its word and kept status`(
    _ error: any Error,
    status: Int32,
  ) {
    let word = UnwordedFailure.naming(error).word.text

    let said = CommandLineFailure(error)

    #expect(said.line.hasPrefix("cowork: error \(word) detail="), "\(said.line)")
    #expect(!said.line.unicodeScalars
      .contains { $0.value == 0x1B || $0.value == 0x202E || $0 == "\n" })
    #expect(said.status == status)
  }
  // @use-case:end binary.surface2.legacy-history#unit-tests.a-failure-ends-a-command-in-one-line
}

private extension LegacyHistoryTests {
  /// A path, an escape sequence, a bidi override and a line break.
  static let hostileDetail = "/tmp/someone/records\u{1B}[31m\u{202E}\nend"

  /// A records root named with an escape sequence, a bidi override and a line
  /// break, holding one legacy record whose file is a link: refused, never
  /// followed.
  static func hostileRoot(in temporary: TemporaryRoot) throws -> URL {
    let root = temporary.url.appending(path: "records\u{1B}[31m\u{202E}\nend")
    let directory = root.appending(path: LegacyRecordsFixture.id)
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    let elsewhere = temporary.url.appending(path: "elsewhere.json")
    try Data("{}".utf8).write(to: elsewhere)
    try FileManager.default.createSymbolicLink(
      at: directory.appending(path: "record.json"),
      withDestinationURL: elsewhere,
    )
    return root
  }

  /// The status `command` exits with: 0 unless it throws one.
  static func status(of command: HistoryCommand) async -> Int32 {
    do {
      try await command.run()
      return 0
    } catch let code as ExitCode {
      return code.rawValue
    } catch {
      return -1
    }
  }
}
