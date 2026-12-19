import CoworkContract
import CoworkRecords
import CoworkWorkers

/// TOLD WHEN A WORKER ASKS ITS CALLER SOMETHING, so a wait already parked is
/// released rather than left to sleep out its bound.
///
/// The other half of `QuestionWatching`: that one is asked by a wait that has
/// not started yet, and this one is said to waits that are already parked. Both
/// exist because the question and the wait race, and the loser must not be a
/// caller asleep on work that is asking it something.
public protocol QuestionNoticing: TurnNoticing {
  func asked(_ id: DispatchID, _ question: Question) async
}
