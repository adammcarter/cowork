// @use-case:tools.sdk-session.a-discovered-server-says-how-to-use-it#texts
/// What a discovered server tells the client's model about using it: what no
/// single tool's description covers. Constants, so every session of one
/// surface answers the same text.
enum SessionInstructions {
  /// For a caller's session, which launches and watches workers.
  static let caller = """
  cowork hands work to other agents, called workers, and watches it for you.

  Launching. dispatch_start, dispatch_reply and dispatch_resume answer with a task, not a \
  result: the worker is still running. Keep the task. It completes when the worker ends, asks \
  you a question, or waits for your reply, and its result says which. Do not call \
  dispatch_status in a loop while a task is working.

  Ids. Where a tool takes id, pass the dispatch-id of a cowork answer, or the task id cowork \
  answered a launch with. Your host's own id for a background task is neither; dispatch_list \
  with scope session lists this session's dispatch ids.

  Questions. A worker that asked a question has stopped and waits for you. Answer it with \
  dispatch_reply.

  Output. dispatch_output reads a worker's output a page at a time. Its transcript is also \
  the resource cowork://dispatch/{id}/stdout, or /stderr; its header says whether a read was \
  whole and how to read on.

  Workers. backend_list says which backends are configured; backend_models lists their models.
  """

  /// For a worker's session, whose parent is waiting on it.
  static let worker = """
  You are a cowork worker: another agent, your parent, gave you this task and is waiting on it.

  tell_parent sends your parent a message while you carry on. Use it for progress worth knowing.

  ask_parent asks your parent a question and waits for the answer. Ask only when you cannot go \
  on without it.

  finish records your outcome, done or not, and what you delivered. Call it when you stop \
  working, then end your turn.
  """
}

// @use-case:end tools.sdk-session.a-discovered-server-says-how-to-use-it#texts
