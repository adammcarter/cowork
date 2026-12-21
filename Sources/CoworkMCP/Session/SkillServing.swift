// @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#protocol
/// The skills a session serves: what is offered, never how the answer is
/// carried. An empty catalogue serves none, and the session then declares no
/// skills extension at all.
package protocol SkillServing: Sendable {
  var skills: [ServedSkill] { get }
}

// @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#protocol
