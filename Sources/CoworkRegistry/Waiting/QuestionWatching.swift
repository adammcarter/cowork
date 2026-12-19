import CoworkContract
import CoworkRecords

/// WHETHER A WORKER IS WAITING ON ITS CALLER RIGHT NOW.
///
/// Asked after the wait registers, for a question already outstanding: nothing about such a worker's record has changed, so this is the
/// only thing that can say the work cannot move without the person asking.
///
/// The mechanism that answers it — the child tool, the conversation, the reply —
/// is a later slice. This is the seam it plugs into, so the rule that a wait is
/// never allowed to sleep on a worker that wants an answer holds whoever ends up
/// supplying the questions.
public protocol QuestionWatching: Sendable {
  func question(for id: DispatchID) async -> Question?
}
