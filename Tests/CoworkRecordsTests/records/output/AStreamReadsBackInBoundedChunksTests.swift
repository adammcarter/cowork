import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.a-stream-reads-back-in-bounded-chunks")
struct AStreamReadsBackInBoundedChunksTests {
  // @use-case:records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.chunks-join-to-the-whole-stream
  @Test(arguments: Adopter.allCases)
  private func `chunks no larger than asked for join to exactly the whole stream`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(adopter)
    let written = Data((0 ..< 10000).map { UInt8($0 % 251) })
    try await stage.output.append(written, to: .stdout, of: stage.id)
    try await stage.output.append(Data("other".utf8), to: .stderr, of: stage.id)

    let chunks = try await chunks(of: .stdout, in: stage, size: 4096)

    #expect(chunks.map(\.count) == [4096, 4096, 1808])
    #expect(chunks.reduce(Data(), +) == written)
    #expect(try await stage.output.read(.stdout, of: stage.id).bytes == written)
  }

  // @use-case:end records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.chunks-join-to-the-whole-stream

  // @use-case:records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.an-empty-stream-or-a-read-past-the-end-is-empty
  @Test(arguments: Adopter.allCases)
  private func `an empty stream or a read past the end answers empty`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(adopter)
    try await stage.output.append(Data("four".utf8), to: .stderr, of: stage.id)

    let silent = try await stage.output.read(.stdout, of: stage.id, from: 0, maximumBytes: 16)
    let atEnd = try await stage.output.read(.stderr, of: stage.id, from: 4, maximumBytes: 16)
    let past = try await stage.output.read(.stderr, of: stage.id, from: 40, maximumBytes: 16)
    let middle = try await stage.output.read(.stderr, of: stage.id, from: 1, maximumBytes: 2)

    #expect(silent.isEmpty)
    #expect(atEnd.isEmpty)
    #expect(past.isEmpty)
    #expect(middle == Data("ou".utf8))
  }

  // @use-case:end records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.an-empty-stream-or-a-read-past-the-end-is-empty

  // @use-case:records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.offsets-count-from-the-oldest-byte-still-kept
  @Test(arguments: Adopter.allCases)
  private func `offsets count from the oldest byte still kept after a trim`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(adopter, ceilings: OutputCeilings(liveBytesPerSource: 10))
    try await stage.output.append(Data("0123456789".utf8), to: .stdout, of: stage.id)
    try await stage.output.append(Data("abcdef".utf8), to: .stdout, of: stage.id)

    let chunks = try await chunks(of: .stdout, in: stage, size: 3)

    #expect(chunks.first == Data("678".utf8))
    #expect(chunks.reduce(Data(), +) == Data("6789abcdef".utf8))
  }
  // @use-case:end records.output.a-stream-reads-back-in-bounded-chunks#unit-tests.offsets-count-from-the-oldest-byte-still-kept
}

// MARK: - Helpers

private extension AStreamReadsBackInBoundedChunksTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  /// One adopter with one dispatch already created.
  struct Stage {
    let output: any OutputStoring
    let id: DispatchID
    let root: TemporaryRoot?

    init(_ adopter: Adopter, ceilings: OutputCeilings = .none) async throws {
      var random = SeededGenerator(seed: 1)
      id = DispatchID(minting: &random, at: 1)
      let record = Record(
        id: id,
        backend: "b",
        intent: "Read in chunks",
        origin: Origin(session: "s"),
        startedAt: Date(timeIntervalSince1970: 1_725_000_000),
      )
      switch adopter {
      case .file:
        let root = try TemporaryRoot()
        try await FileRecordStore(root: root.url).create(record)
        output = FileOutputStore(root: root.url, ceilings: ceilings)
        self.root = root
      case .memory:
        let records = MemoryRecordStore()
        try await records.create(record)
        output = MemoryOutputStore(records: records, ceilings: ceilings)
        root = nil
      }
    }
  }

  /// Walks a stream from its start, each read beginning where the last ended,
  /// until a read answers empty.
  func chunks(of stream: WorkerStream, in stage: Stage, size: Int) async throws -> [Data] {
    var chunks: [Data] = []
    var offset = 0
    while true {
      let chunk = try await stage.output.read(
        stream,
        of: stage.id,
        from: offset,
        maximumBytes: size,
      )
      guard !chunk.isEmpty, chunks.count < 1000 else { return chunks }
      chunks.append(chunk)
      offset += chunk.count
    }
  }
}
