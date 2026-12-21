import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.a-callers-session-serves-coworks-skills#served
extension SDKSession {
  /// The host's skills, served through the SDK's skills extension. Called
  /// before the server starts and after the resource handlers are set, so
  /// cowork's own listing stays the one resources/list answers.
  ///
  /// A host with no skills, a worker's, serves none and never calls the SDK,
  /// since even an empty catalogue declares the extension. A skill the SDK
  /// refuses is said once on stderr and left out; the others are served.
  func serveSkills(on server: Server) async {
    var packages: [SkillPackage] = []
    for skill in host.skills {
      do {
        try packages.append(SkillPackage(
          path: skill.name,
          files: [Skill.manifestFileName: Data(skill.document)],
        ))
      } catch {
        // The SDK says why in its validation error; that goes to stderr only.
        let reason = (error as? SkillPackage.ValidationError)?.message ?? "not a skill"
        await reporter.announce([SkillRefused(name: skill.name, reason: reason)])
      }
    }
    guard !packages.isEmpty else { return }
    await server.serveSkills(packages, listsInResources: false)
  }
}

// @use-case:end tools.sdk-session.a-callers-session-serves-coworks-skills#served
