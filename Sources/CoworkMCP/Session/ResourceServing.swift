import CoworkToolKit

/// The resources a session serves: what a listing and a read answer, never how
/// the answer is carried. The session wraps these in its own reply.
package protocol ResourceServing: Sendable {
  var templates: JSON { get }
  /// One page of the listing. `cursor` is the request's `cursor` member as
  /// sent, `nil` when it was absent.
  func list(cursor: JSON?) async throws(ResourceRefusal) -> JSON
  /// One resource. `uri` is the request's `uri` member as sent.
  func read(uri: JSON) async throws(ResourceRefusal) -> JSON
}
