import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

/// What a session asks its daemon for while it is attached.
/// `Codable` because this is what crosses the socket: one ask is one
/// newline-terminated line, and a line that will not decode into one of these
/// is refused BY NAME without costing the connection.
public enum SessionAsk: Sendable, Codable {
  /// Start a worker on this row.
  ///
  /// The request's own origin is IGNORED and replaced with the one derived from
  /// what the session said when it attached, so a session can never file work
  /// under another session's name — and so a record can never be stamped with
  /// the daemon's own process, which would say every dispatch on the machine
  /// came from one place.
  case start(LaunchRequest, row: String)
  /// Stop one of this session's own workers. A session may not cancel work it
  /// did not start.
  case cancel(DispatchID)
  /// Correlated variants leave the original Codable cases unchanged.
  case startCorrelated(request: String, launch: LaunchRequest, row: String)
  case cancelCorrelated(request: String, id: DispatchID)
  /// One page of a stream. `from` is absent from asks written before a page
  /// could be read from the end, and those read from the start.
  case output(
    request: String,
    id: DispatchID,
    stream: OutputSource,
    offset: Int?,
    limit: Int,
    from: OutputAnchor? = nil,
  )
  case sessionRoles(request: String)
  case backends(request: String, backend: String?)
  case backendModels(request: String, backend: String?)
  case backendProve(request: String, backend: String)
  case status(request: String, id: String)
  case wait(request: String, id: String, milliseconds: Int64)
  case list(request: String, filter: LedgerFilter, token: String?, offset: Int?, limit: Int)
  case declare(request: String, id: DispatchID, report: DeclaredOutcome)
  case conversation(request: String, id: DispatchID, command: ConversationCommand)
  case conversationStatus(request: String, id: DispatchID)
  case showed(request: String, id: DispatchID, count: Int)
  case followUp(request: String, predecessor: DispatchID, launch: LaunchRequest)
  case tags(request: String, filter: LedgerFilter)
  /// Note a host task as watching one dispatch. The task is a string here so a
  /// spelling that is not a task id is refused by name, not as an unreadable line.
  /// `start` is where the watch begins, anchored by the asker to what it
  /// delivered; with none, the daemon reckons it from the record as it notes.
  case noteTask(
    request: String,
    task: String,
    dispatch: DispatchID,
    watch: TaskWatch,
    start: WatchStart? = nil,
  )
  /// Where a noted task stands, reckoned from its dispatch's record.
  case readTask(request: String, task: String)
  /// End a noted task, once.
  case endTask(request: String, task: String, progress: TaskProgress)
  /// Stop the worker a noted task watches. Holding the task id is enough: a
  /// host that reconnected under a new label still holds it. Every other
  /// cancel still asks whether this session owns the work.
  case stopTask(request: String, task: String)
  /// Retire, unless a session other than the asker is attached. Asked by a
  /// session that started this daemon and closed before it used it, so that
  /// a daemon nobody needs does not outlive it, and one somebody does is kept.
  case retireIfAlone(request: String)
}
