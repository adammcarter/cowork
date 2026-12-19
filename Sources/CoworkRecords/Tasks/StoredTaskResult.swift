/// A task result as a note on disk holds it, in either build's shape: the
/// cases `TaskResult` has, with a failure that may still be its old text.
enum StoredTaskResult: Decodable {
  case ended(Ending)
  case askedItsCaller(number: Int, text: String)
  case awaitingInput(turn: Int)
  case noSuchDispatch(DispatchID)
  case settlementFault(StoredTaskFailure)
  case recordUnreadable(StoredTaskFailure)
}
