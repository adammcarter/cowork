import CoworkConfig
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import Foundation

/// The standalone probe cannot import Swift Testing's runtime through TestSupport.
actor ProbeDaemon: DaemonCalling {
  /// Where a child call is written down, so a test can see that it TOOK EFFECT
  /// rather than only that a reply came back. The two are different facts: one
  /// measured run wrote the statement and still said nothing.
  private let journal: String?
  /// A role directory read for the session's roles ask. Set, the probe also
  /// answers the asks a session's diagnostics make: one backend listing, and
  /// one dispatch seen running on the first read and ended on every later one.
  private let roles: String?
  /// How many times the session's dispatches were listed.
  private(set) var listings = 0
  /// Every wait for the first listing, resumed when it comes.
  private var awaitingListing: [CheckedContinuation<Void, Never>] = []

  init(journal: String? = nil, roles: String? = nil) {
    self.journal = journal
    self.roles = roles
  }

  func attach(_ hello: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  func call(_ ask: SessionAsk) -> RegistryResult {
    switch ask {
    case let .status(_, spelling):
      guard let id = DispatchID(spelling) else { return .failed(LedgerFailure.invalidID.said) }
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
    case .conversationStatus: return .failed(ConversationFailure.notConversation.said)
    case .backends where roles != nil:
      return .backends(BackendsListing(rows: []))
    case .sessionRoles:
      guard let roles
      else { return .failed(DaemonRefusal.requestMalformed("No roles staged in this probe").said)
      }
      return .sessionRoles(RoleFiles().read(directory: roles, project: true))
    case .list where roles != nil:
      listings += 1
      releaseListingWaits()
      return .listed(token: "probe", records: [watched], nextOffset: nil, refusals: [])
    default: return .failed(DaemonRefusal
        .requestMalformed("Only status and child calls are scripted in this probe").said)
    }
  }

  func close() {}

  /// Returns once the session's dispatches have been listed, or once this
  /// task is cancelled.
  func listed() async {
    await withTaskCancellationHandler {
      await withCheckedContinuation { waiter in
        if listings > 0 || Task.isCancelled {
          waiter.resume()
        } else {
          awaitingListing.append(waiter)
        }
      }
    } onCancel: {
      Task {
        await self.releaseListingWaits()
      }
    }
  }

  private func releaseListingWaits() {
    let waiting = awaitingListing
    awaitingListing = []
    for waiter in waiting {
      waiter.resume()
    }
  }

  /// The one dispatch the probe's diagnostics watch: running at first, then
  /// out of time with a settlement that faulted.
  private var watched: Record {
    var record = Record(
      id: Self.dispatch,
      backend: "probe",
      intent: "Prove diagnostics",
      origin: Origin(session: "probe"),
      startedAt: Date(timeIntervalSince1970: 0),
      pid: 4242,
    )
    if listings > 1 {
      record.ending = Ending(state: .timedOut, at: Date(timeIntervalSince1970: 60), exitStatus: nil)
      record.completion = Completion(at: Date(timeIntervalSince1970: 60), processObserved: true)
      record.settlementFault = "PRIVATE-PATH"
    }
    return record
  }

  static let dispatch = DispatchID("d_00000000000000000000000002") ?? {
    var generator = SystemRandomNumberGenerator()
    return DispatchID(minting: &generator, at: 2)
  }()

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
