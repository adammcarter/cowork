import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation

/// The standalone probe cannot import Swift Testing's runtime through TestSupport.
actor ProbeDaemon: DaemonCalling {
  /// Where a child call is written down, so a test can see that it TOOK EFFECT
  /// rather than only that a reply came back. The two are different facts: one
  /// measured run wrote the statement and still said nothing.
  private let journal: String?

  init(journal: String? = nil) {
    self.journal = journal
  }

  func attach(_ hello: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  func call(_ ask: SessionAsk) -> RegistryResult {
    switch ask {
    case let .status(_, spelling):
      guard let id = DispatchID(spelling) else { return .refused(.invalidID) }
      return .status(Record(
        id: id,
        backend: "probe",
        intent: "Prove stdio",
        origin: Origin(session: "probe"),
        startedAt: Date(),
      ))
    case .declare:
      note("declare")
      var settled = ConversationJournal()
      // Not `.running`, so a declaration is not followed by a turn boundary
      // this probe has no conversation to serve.
      settled.phase = .closing
      return .conversation(settled)
    case let .conversation(_, _, command):
      note(String(describing: command))
      return .conversation(ConversationJournal())
    case .conversationStatus: return .conversationRefused(.notConversation)
    default: return .malformed("Only status and child calls are scripted in this probe")
    }
  }

  func close() {}

  private func note(_ line: String) {
    guard let journal else { return }
    let handle = FileHandle(forWritingAtPath: journal) ?? {
      FileManager.default.createFile(atPath: journal, contents: nil)
      return FileHandle(forWritingAtPath: journal)
    }()
    guard let handle else { return }
    handle.seekToEndOfFile()
    handle.write(Data((line + "\n").utf8))
    try? handle.close()
  }
}
