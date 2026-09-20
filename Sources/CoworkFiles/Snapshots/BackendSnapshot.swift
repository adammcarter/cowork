import CryptoKit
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

  //: @use-case:files.snapshots.a_fingerprint_cannot_be_read_back#code
  /// The one string an acknowledgement names this issuer by.
  ///
  /// A digest over a typed, length-delimited encoding rather than the fields'
  /// own text: a fingerprint travels into a caller's logs, and one that could be
  /// read back would be a disclosure channel for the commitments that exist
  /// precisely so nothing is disclosed.
  public var digest: String {
    var canonical = Array("cw-backend-snapshot-v1\n".utf8)
    canonical += Array("fields|L\(fields.count)\n".utf8)
    for field in fields {
      // `name|V<count>:<bytes>`, the count in canonical decimal, so no byte a
      // value carries can masquerade as structure and no two different field
      // sets can encode the same way.
      canonical += Array("\(field.name)|V\(field.value.utf8.count):".utf8)
      canonical += Array(field.value.utf8)
      canonical.append(0x0A)
    }
    return "cw-fp-" + SHA256.hash(data: Data(canonical)).map { String(format: "%02x", $0) }.joined()
  }

  //: @use-case:end files.snapshots.a_fingerprint_cannot_be_read_back#code

  //: @use-case:files.snapshots.an_issuer_is_compared_exactly_field_by_field#code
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

  //: @use-case:end files.snapshots.an_issuer_is_compared_exactly_field_by_field#code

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
