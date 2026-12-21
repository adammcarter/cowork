// @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#protocol
/// One skill a session serves: its name, which is also the last segment of
/// its address, and its SKILL.md exactly as shipped. A value, so the session
/// decides how it is carried and the host only what it is.
package struct ServedSkill: Sendable, Equatable {
  package let name: String
  package let document: [UInt8]

  package init(name: String, document: [UInt8]) {
    self.name = name
    self.document = document
  }
}

// @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#protocol
