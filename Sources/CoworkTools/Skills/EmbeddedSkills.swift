import CoworkMCP

// @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#catalogue
/// cowork's own skills, built into the binary from the repository's
/// skills/<name>/SKILL.md through the links beside this file, so a host that
/// attaches cowork can read them with no skill folder installed.
enum EmbeddedSkills {
  /// The three, in the order they are listed.
  static let all = [
    ServedSkill(name: "cowork-dispatch", document: PackageResources.cowork_dispatch_md),
    ServedSkill(name: "cowork-setup", document: PackageResources.cowork_setup_md),
    ServedSkill(name: "cowork-workers", document: PackageResources.cowork_workers_md),
  ]
}

// @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#catalogue
