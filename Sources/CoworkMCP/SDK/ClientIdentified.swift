import CoworkToolKit

// @use-case:tools.sdk-session.the-session-names-its-client-once#event
/// The client a session serves, as the first request that names it says:
/// whether it declared the tasks extension, then its own name and version.
///
/// The name and version are the client's text, so they come last, and the
/// line passes them through the escape and bound every diagnostic field does.
struct ClientIdentified: DiagnosticReporting {
  let name: String
  let version: String
  let isDeclaringTasks: Bool

  var level: DiagnosticLevel {
    .info
  }

  var event: String {
    "client.identified"
  }

  var dispatch: String? {
    nil
  }

  var fields: [(name: String, value: String)] {
    [("tasks", isDeclaringTasks ? "yes" : "no"), ("name", name), ("version", version)]
  }

  var data: JSON {
    [
      "event": "client.identified",
      "tasks": .bool(isDeclaringTasks),
      "name": .string(name),
      "version": .string(version),
    ]
  }
}

// @use-case:end tools.sdk-session.the-session-names-its-client-once#event
