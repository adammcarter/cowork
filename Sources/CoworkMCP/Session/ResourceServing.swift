import CoworkToolKit

/// The resources a session serves: what a listing and a read answer, never how
/// the answer is carried. Each server wraps these in its own reply.
package protocol ResourceServing: Sendable {
  var templates: JSON { get }
  /// One page of the listing. `cursor` is the request's `cursor` member as
  /// sent, `nil` when it was absent.
  func list(cursor: JSON?) async throws(ResourceRefusal) -> JSON
  /// One resource. `uri` is the request's `uri` member as sent.
  func read(uri: JSON) async throws(ResourceRefusal) -> JSON
}

package extension ResourceServing {
  func list(
    _ params: JSON,
    id: RPCID,
  ) async -> JSON {
    do {
      return try await RPCReply.result(list(cursor: params.object?["cursor"]), id: id.json)
    } catch {
      return RPCReply.error(error.code, error.message, id: id.json)
    }
  }

  func read(
    _ params: JSON,
    id: RPCID,
  ) async -> JSON {
    do {
      return try await RPCReply.result(read(uri: params["uri"]), id: id.json)
    } catch {
      return RPCReply.error(error.code, error.message, id: id.json)
    }
  }
}
