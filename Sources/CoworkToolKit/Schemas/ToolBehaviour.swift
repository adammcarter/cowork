/// What a host is told each tool DOES, beyond its schema.
///
/// These four hints are how a client decides what to auto-approve and what to
/// put in front of a person. They were set per FAMILY — one set for every read
/// tool, one for every write tool — and twelve tools do not behave alike just
/// because they are registered together. `backend_models` lists catalogues and
/// was advertised as a write; `dispatch_output` reads bytes off disk and was
/// advertised as reaching the open world.
///
/// So they are set per tool, from what the tool actually does. A tool with no
/// entry keeps its family's defaults, which is what a role template gets.
package struct ToolBehaviour: Equatable, Sendable {
  /// Does not change anything. A host may auto-approve on this, so it is a
  /// promise rather than a description.
  package let readOnly: Bool
  /// May undo or destroy work that exists. Ending a run is destructive even
  /// though it deletes no data: what it destroys is the run's future.
  package let destructive: Bool
  /// Calling it twice leaves the same state as calling it once.
  package let idempotent: Bool
  /// Reaches something outside this machine's records — a process, a network.
  package let openWorld: Bool

  package init(readOnly: Bool, destructive: Bool, idempotent: Bool, openWorld: Bool) {
    self.readOnly = readOnly
    self.destructive = destructive
    self.idempotent = idempotent
    self.openWorld = openWorld
  }

  package static func of(_ name: String) -> ToolBehaviour? {
    behaviours[name]
  }

  /// Reading: local records, nothing changed, nothing outside this machine.
  private static let reads = ToolBehaviour(
    readOnly: true, destructive: false, idempotent: true, openWorld: false,
  )

  /// Writing to cowork's own records: changes something, but reaches nothing
  /// outside and is not undoing anything.
  private static let writesLocally = ToolBehaviour(
    readOnly: false, destructive: false, idempotent: false, openWorld: false,
  )

  /// Ending something that was running. Destructive because the run cannot be
  /// resumed afterwards, and idempotent because ending it twice leaves it in
  /// the same place.
  private static let ends = ToolBehaviour(
    readOnly: false, destructive: true, idempotent: true, openWorld: false,
  )

  /// Launching a worker: a process starts, money is spent, and neither is
  /// taken back by calling it again.
  private static let launches = ToolBehaviour(
    readOnly: false, destructive: false, idempotent: false, openWorld: true,
  )

  private static let behaviours: [String: ToolBehaviour] = [
    // Reading what cowork already knows.
    "dispatch_list": reads,
    "dispatch_tags": reads,
    "dispatch_status": reads,
    "dispatch_wait": reads,
    "dispatch_output": reads,
    "backend_list": reads,

    // Reading, but the answer may come from the backend itself.
    "backend_models": ToolBehaviour(
      readOnly: true, destructive: false, idempotent: true, openWorld: true,
    ),

    // Starting work. `backend_prove` belongs here rather than with the other
    // `backend_` tools: it runs a worker and has it write a file.
    "dispatch_start": launches,
    "dispatch_resume": launches,
    "backend_prove": launches,

    // Speaking to work that is already running.
    "dispatch_reply": writesLocally,
    "ask_parent": writesLocally,
    "tell_parent": writesLocally,

    // Ending it.
    "dispatch_cancel": ends,
    "dispatch_finish": ends,
    "finish": ends,
  ]
}
