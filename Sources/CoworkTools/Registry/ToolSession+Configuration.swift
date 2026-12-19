import CoworkToolKit

// @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#note
extension ToolSession {
  /// The note an answer carries while the file on disk has changed since this
  /// session attached and the new one loads.
  static let staleConfiguration: JSON = [
    "state": "stale",
    "applies-on": "reconnect",
    "notice": "configuration.changed_since_attach",
  ]

  /// The tools whose plain answer carries the note: every one that reports
  /// one dispatch, as every task's ending does, and the list.
  static func carriesConfiguration(_ tool: String) -> Bool {
    reportsOneDispatch(tool) || tool == "dispatch_list"
  }

  /// The answer, with `configuration` beside its fields when the file has
  /// changed since this session attached. Silence otherwise.
  func notingConfiguration(_ answered: JSON) async -> JSON {
    guard answered["structuredContent"].object != nil, await configuration.isStale()
    else { return answered }
    return Self.adding("configuration", Self.staleConfiguration, to: answered)
  }
}

// @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#note
