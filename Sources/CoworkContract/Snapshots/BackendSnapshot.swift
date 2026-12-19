import Foundation

/// The identity of the thing that issued a continuation handle: every stable
/// input that decides what the process IS, measured field by field.
///
/// A handle is an opaque string and means nothing without its issuer, so cowork
/// records that issuer and compares it EXACTLY at follow-up. No "close enough",
/// no precedence, and no field cowork decides is cosmetic: a package upgrade
/// that rewrote the executable and a credential swap that means a different
/// account are indistinguishable to cowork, and it says so rather than choosing.
///
/// The fields are kept rather than only their digest, because a refusal owes
/// the caller a question they can put to their user — which needs both ends of
/// every field that moved, and a digest has neither.
public struct BackendSnapshot: Sendable, Codable, Equatable {
  public let fields: [BackendField]

  public init(fields: [BackendField]) {
    self.fields = fields
  }

  // @use-case:files.snapshots.an-issuer-is-compared-exactly-field-by-field#code
  /// Every field of this issuer that is not the same in `other`, in a fixed
  /// order so two refusals about one change read the same way twice.
  public func differences(to other: BackendSnapshot) -> [BackendDifference] {
    let theirs = Dictionary(other.fields.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in
      first
    })
    let mine = Set(fields.map(\.name))
    var moved = fields.compactMap { field in
      difference(field.name, from: field, to: theirs[field.name])
    }
    moved += other.fields.filter { !mine.contains($0.name) }
      .compactMap { difference($0.name, from: nil, to: $0) }
    return moved
  }

  // @use-case:end files.snapshots.an-issuer-is-compared-exactly-field-by-field#code

  /// A list encoded so that `["a", "bc"]` and `["ab", "c"]` cannot encode alike,
  /// and so a reader can see what actually moved.
  public static func list(_ values: [String]) -> String {
    "[" + values.map { value in
      "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }.joined(separator: ", ") + "]"
  }

  private func difference(
    _ name: String,
    from mine: BackendField?,
    to theirs: BackendField?,
  ) -> BackendDifference? {
    guard mine?.value != theirs?.value else { return nil }
    return BackendDifference(
      field: name,
      before: Self.shown(mine, moved: false),
      after: Self.shown(theirs, moved: true),
    )
  }

  private static func shown(_ field: BackendField?, moved: Bool) -> String {
    guard let field else { return "absent" }
    guard field.committed else { return field.value }
    return moved ? BackendDifference.nowCommitted : BackendDifference.wasCommitted
  }
}
