import CoworkToolKit

// @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#refused
/// A skill the SDK would not serve, said once when the session starts. The
/// session goes on serving the others; the reason is the SDK's own words.
struct SkillRefused: DiagnosticReporting {
  let name: String
  let reason: String

  var level: DiagnosticLevel {
    .error
  }

  var event: String {
    "skill.refused"
  }

  var dispatch: String? {
    nil
  }

  var fields: [(name: String, value: String)] {
    [("name", name), ("reason", reason)]
  }

  var data: JSON {
    ["event": "skill.refused", "name": .string(name), "reason": .string(reason)]
  }
}

// @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#refused
