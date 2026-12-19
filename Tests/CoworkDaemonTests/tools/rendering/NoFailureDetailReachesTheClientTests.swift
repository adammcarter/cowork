import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.stored-text-never-crosses-the-socket
  @Test(arguments: Carrier.allCases)
  func `the text kept beside a stored word never crosses the socket`(carrier: Carrier) throws {
    let record = Self.storedRecord()

    let line = try Self.line(carrying: record, by: carrier)
    let back = try WireCoder().decode(SessionAnswer.self, from: line)

    #expect(line.contains("credential_source"), "the word crosses: \(line)")
    for fragment in Self.fragments {
      #expect(!line.contains(fragment), "\(carrier) carries \(fragment): \(line)")
    }
    #expect(Self.endings(in: back.result).allSatisfy { $0.detail == nil })
    #expect(Self.records(in: back.result).allSatisfy { $0.settlementFaultDetail == nil })
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.stored-text-never-crosses-the-socket

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-old-task-note-reads-as-its-word
  @Test
  func `a task note that held a failure's text still reads, as that failure's word`() throws {
    let old = #"{"completed":{"_0":{"settlementFault":{"_0":"/Users/someone/out: refused"}}}}"#
    let unread = #"{"completed":{"_0":{"recordUnreadable":{"_0":"/Users/someone/rec: bad"}}}}"#

    let faulted = try JSONDecoder().decode(TaskProgress.self, from: Data(old.utf8))
    let unreadable = try JSONDecoder().decode(TaskProgress.self, from: Data(unread.utf8))

    #expect(faulted == .completed(.settlementFault(SaidFailure(
      word: .fault("settlement.faulted"),
      id: nil,
    ))))
    #expect(unreadable == .completed(.recordUnreadable(SaidFailure(
      word: .fault("unreadable"),
      id: nil,
    ))))
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-old-task-note-reads-as-its-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-greeting-note-says-words
  @Test
  func `a greeting's notes name refused records and connections by word, their text on stderr`(
  ) async throws {
    let memory = MemoryRecordStore()
    let unreadable = RecordStoreFailure.unreadable(DaemonStage.id(3), Self.hostile)
    let refused = SocketRefusal.connectionRefused(reason: Self.hostile, count: 2)
    await memory.refuseInventory([unreadable])
    let stage = try DaemonStage(over: memory)
    await stage.acceptor.refuseConnections(refused)
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    guard case let .serving(notes, _) = await session.greeting else {
      Issue.record("refusals are notes, not a refusal")
      await stage.stop(running)
      return
    }
    #expect(notes == [
      "cowork: refused to adopt a record — " + unreadable.said.spoken,
      "cowork: refused connections — " + refused.said.spoken,
    ])
    for note in notes {
      for fragment in Self.fragments + ["CoworkRecords", "DispatchID"] {
        #expect(!note.contains(fragment), "the greeting carries \(fragment): \(note)")
      }
    }
    let lines = await stage.failures.lines
    #expect(lines.contains(FailureLine.of(unreadable)))
    #expect(lines.contains(FailureLine.of(refused)))
    await stage.stop(running)
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-greeting-note-says-words
}

extension NoFailureDetailReachesTheClientTests {
  /// Every answer a stored record or ending crosses the socket in.
  enum Carrier: CaseIterable, Sendable {
    case status
    case list
    case wait
    case taskNote
  }
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/Users/someone/.cowork/.env: CoworkConfig.CredentialSourceFault "
    + "\u{1B}[31m\nsecond line"

  static let fragments = ["/Users/someone", "CoworkConfig.CredentialSourceFault", "second line"]

  static func storedRecord() -> Record {
    var record = Record(
      id: DaemonStage.id(5),
      backend: "c",
      intent: "Refused",
      origin: Origin(session: "s_one"),
      startedAt: Date(timeIntervalSince1970: 1),
      ending: Ending(
        state: .failed,
        at: Date(timeIntervalSince1970: 2),
        reason: "credential_source",
        detail: hostile,
      ),
    )
    record.settlementFault = "settlement.output_unsealed"
    record.settlementFaultDetail = hostile
    return record
  }

  static func line(carrying record: Record, by carrier: Carrier) throws -> String {
    let ending = try #require(record.ending)
    let result: RegistryResult = switch carrier {
    case .status: .status(record)
    case .list: .listed(token: "t", records: [record], nextOffset: nil, refusals: [])
    case .wait: .waited(.ended(ending))
    case .taskNote: try .taskNote(TaskNote(
        task: #require(TaskID("c3RvcmVkLXRleHQtdGFzaw")),
        dispatch: record.id,
        watch: .launch,
        session: "s_one",
        createdAt: Date(timeIntervalSince1970: 3),
        progress: .completed(.ended(ending)),
      ))
    }
    return try String(
      decoding: WireCoder().encode(SessionAnswer(request: "r", result: result)),
      as: UTF8.self,
    )
  }

  static func records(in result: RegistryResult) -> [Record] {
    switch result {
    case let .status(record): [record]
    case let .listed(_, records, _, _): records
    default: []
    }
  }

  static func endings(in result: RegistryResult) -> [Ending] {
    switch result {
    case let .waited(.ended(ending)): [ending]
    case let .taskNote(note):
      if case let .completed(.ended(ending)) = note.progress {
        [ending]
      } else {
        []
      }
    default: records(in: result).compactMap(\.ending)
    }
  }
}
