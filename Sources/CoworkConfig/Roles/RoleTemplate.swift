import Foundation

public struct RoleTemplate: Codable, Sendable {
  public let toolName: String
  public let description: String
  public let slots: [RoleSlot]
  public let template: String
  public let standing: String?
  /// The file these bytes were read from, and a digest of them. Absent — never
  /// invented — for a template parsed from text that came from no file.
  public private(set) var origin: String?
  public private(set) var digest: String?

  /// The same template, knowing where it came from.
  public func read(from origin: String, digest: String) -> RoleTemplate {
    var copy = self
    copy.origin = origin
    copy.digest = digest
    return copy
  }

  public static func parse(_ text: String, project: Bool) throws -> RoleTemplate {
    try RoleParsing.parse(text, project: project)
  }

  public func render(task: String) throws -> String {
    try render(template, values: ["task": task])
  }

  public func render(_ text: String, values: [String: String]) throws -> String {
    guard Set(values.keys).isSubset(of: Set(slots.map(\.name))),
          slots.allSatisfy({ !$0.required || values[$0.name]?.isEmpty == false })
    else { throw RoleFailure.invalidSlot }
    return try RoleRendering.render(text, values: values, names: Set(slots.map(\.name)))
  }
}
