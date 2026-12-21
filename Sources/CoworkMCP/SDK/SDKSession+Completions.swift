import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.a-transcript-address-offers-completions#completions
extension SDKSession {
  /// The host's completions, answered through the SDK.
  ///
  /// A low-level handler, not the SDK's completion registry, so that cowork
  /// matches the template and argument itself and says what it knows of
  /// `total` and `hasMore`. cowork has no prompts, so a prompt reference, or
  /// a reference kind the SDK does not know, has nothing to complete.
  func serveCompletions(on server: Server) async {
    await server.setHandler(for: Complete.self) { [self] params, _ in
      try await complete(params)
    }
  }

  private func complete(_ params: Complete.Parameters) async throws -> Complete.Result {
    guard case let .resource(reference) = params.reference else {
      return Complete.Result(completion: Complete.Result.Completion(values: [], total: 0))
    }
    // An attachment that failed leaves the daemon unable to list, which the
    // host answers as an empty list, never as an error.
    _ = try? await introduce().value
    let completion = await host.complete(
      template: reference.uri,
      argument: params.argument.name,
      typed: params.argument.value,
    )
    return try Complete.Result(completion: JSONDecoder().decode(
      Complete.Result.Completion.self,
      from: Data(completion.bytes()),
    ))
  }
}

// @use-case:end tools.sdk-session.a-transcript-address-offers-completions#completions
