import CoworkToolKit

package protocol DiagnosticReporting: Sendable {
  var level: DiagnosticLevel { get }
  /// The event's fields, as its stderr line carries them.
  var data: JSON { get }
  /// The closed event word, such as `worker.spawned`.
  var event: String { get }
  /// The dispatch the event is about, when it is about one.
  var dispatch: String? { get }
  /// The event's other fields, in the order they are said; free text last.
  var fields: [(name: String, value: String)] { get }
}
