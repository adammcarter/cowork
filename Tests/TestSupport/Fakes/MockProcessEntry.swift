import CoworkContract
import CoworkRecords

/// One made-up process in a `MockProcessTable`.
struct MockProcessEntry {
  let birth: ProcessStartTime
  let group: Int32
  let ignoresTerm: Bool
  /// The kernel's wait status once it has gone; nil while it lives.
  var status: Int32?

  var isAlive: Bool {
    status == nil
  }
}
