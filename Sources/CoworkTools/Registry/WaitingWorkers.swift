import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import Foundation

/// Who is waiting on the caller, counted fresh for every reply.
///
/// An agent that never started a monitor learns a child has spoken only by
/// calling status on the right dispatch at the right moment, and nothing
/// prompts it to — so a blocked worker waits on a parent that has no way of
/// finding out. The fix is to answer the question nobody asked, on every reply,
/// including replies about nothing to do with dispatches.
///
/// A question and unread words are counted SEPARATELY and never summed: a
/// question has stopped a worker dead and an unread message has not, and one
/// number would leave the caller unable to tell which it is looking at.
struct WaitingWorkers: Sendable {
  let daemon: any DaemonCalling
  let session: String
  /// How many of the session's dispatches are examined for one reply. A caller
  /// with more running work than this is told about the oldest of it rather
  /// than made to wait on an unbounded scan for every tool call.
  static let ceiling = 64

  /// The line and the fact, or nil when nothing is outstanding — because a
  /// line that is always there is a line nobody reads.
  func banner() async -> (text: String, fields: JSON)? {
    var questions: [String] = []
    var unread: [(id: String, count: Int)] = []
    for record in await running() {
      guard let view = await conversation(record.id) else { continue }
      if view.journal.pending != nil {
        questions.append(record.id.value)
      }
      if view.unreadMessages > 0 {
        unread.append((record.id.value, view.unreadMessages))
      }
    }
    guard !questions.isEmpty || !unread.isEmpty else { return nil }
    var clauses: [String] = []
    if !questions.isEmpty {
      clauses.append("waiting-on-you: " + count(questions.count, "question")
        + " (" + questions.joined(separator: ", ") + ")")
    }
    if !unread.isEmpty {
      clauses.append("unread: " + count(unread.reduce(0) { $0 + $1.count }, "message")
        + " (" + unread.map(\.id).joined(separator: ", ") + ")")
    }
    return (clauses.joined(separator: "; "), [
      "questions": .integer(Int64(questions.count)),
      "question-ids": .array(questions.map(JSON.string)),
      "unread-messages": .integer(Int64(unread.reduce(0) { $0 + $1.count })),
      "unread-ids": .array(unread.map { .string($0.id) }),
    ])
  }

  /// This session's dispatches that have not ended. An ended dispatch is
  /// nothing outstanding, whatever its journal still holds.
  private func running() async -> [Record] {
    guard let result = try? await daemon.call(.list(
      request: UUID().uuidString,
      filter: LedgerFilter(session: session),
      token: nil,
      offset: nil,
      limit: Self.ceiling,
    )), case let .listed(_, records, _, _) = result else { return [] }
    return records.filter { $0.ending == nil }
  }

  private func conversation(_ id: DispatchID) async -> ConversationView? {
    guard let result = try? await daemon
      .call(.conversationStatus(request: UUID().uuidString, id: id)),
      case let .conversationStatus(view) = result else { return nil }
    return view
  }

  private func count(_ number: Int, _ noun: String) -> String {
    "\(number) " + noun + (number == 1 ? "" : "s")
  }
}
