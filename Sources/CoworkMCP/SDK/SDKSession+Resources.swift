import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#resources
extension SDKSession {
  /// The host's resources, answered through the SDK in cowork's own words.
  ///
  /// Low-level handlers, not the SDK's resource registry: the registry's list
  /// refuses every cursor, and its template matcher percent-decodes, so it
  /// would accept and refuse different addresses than the host does. The
  /// listing and the read wait on the daemon's attachment; the template does
  /// not, as before.
  func serveResources(on server: Server) async {
    let templates = host.templates
    await server.setHandler(for: ListResourceTemplates.self) { _, _ in
      try Self.decode(templates)
    }
    await server.setHandler(for: ListResources.self) { [self] params, _ in
      try await listResources(cursor: params.cursor.map(JSON.string))
    }
    await server.setHandler(for: ReadResource.self) { [self] params, _ in
      try await readResource(uri: .string(params.uri))
    }
  }

  // @use-case:tools.sdk-session.a-new-transcript-is-announced#announce-on-listen-streams
  /// Tells every listen stream that asked for resource list changes that the
  /// listing has grown, so a client lists again instead of answering from the
  /// list it fetched when it connected. The SDK publishes it to those streams
  /// only, since this session declares `listChanged`; a server that has
  /// stopped has no stream left to tell, so its refusal is not an error.
  func announceTranscriptsChanged(on server: Server) async {
    try? await server.notify(ResourceListChangedNotification.message())
  }

  // @use-case:end tools.sdk-session.a-new-transcript-is-announced#announce-on-listen-streams

  private func listResources(cursor: JSON?) async throws -> ListResources.Result {
    try await attachForResources()
    do {
      return try await Self.decode(host.list(cursor: cursor))
    } catch let refusal as ResourceRefusal {
      throw Self.error(refusal)
    }
  }

  private func readResource(uri: JSON) async throws -> ReadResource.Result {
    try await attachForResources()
    do {
      return try await Self.decode(host.read(uri: uri))
    } catch let refusal as ResourceRefusal {
      throw Self.error(refusal)
    }
  }

  private func attachForResources() async throws {
    do {
      try await introduce().value
    } catch {
      throw Self.error(ResourceRefusal(code: -32001, message: host.introductionFailure.spoken))
    }
  }

  /// A refusal sent with its own code and words: `serverError` is the one
  /// case the SDK writes as given.
  private static func error(_ refusal: ResourceRefusal) -> MCPError {
    MCPError.serverError(
      code: MCPError.Code(rawValue: Int(refusal.code)),
      message: Excerpt.of(refusal.message),
    )
  }

  private static func decode<Result: Decodable>(_ value: JSON) throws -> Result {
    try JSONDecoder().decode(Result.self, from: Data(value.bytes()))
  }
}

// @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#resources
