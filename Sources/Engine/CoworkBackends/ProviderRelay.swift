import CoworkConfig
import Foundation

public func providerRelay(
  http: any CatalogueHTTP = catalogueHTTP(),
  credentials: any Credentials,
  clock: any Clock<Duration> = ContinuousClock(),
  bounds: BackendBounds = BackendBounds(),
) -> any ProviderRelaying {
  ProviderRelay(
    http: http,
    secrets: BackendSecrets(credentials: credentials),
    clock: clock,
    bounds: bounds,
  )
}

struct ProviderRelay: ProviderRelaying {
  let http: any CatalogueHTTP
  let secrets: BackendSecrets
  let clock: any Clock<Duration>
  let bounds: BackendBounds

  func perform(
    _ provider: any ProviderDescribing,
    model: String,
    task: String,
    standing: String?,
  ) async throws -> Data {
    let secret = try secrets.resolve(provider.credential)
    let request = try ProviderRequest.build(
      provider,
      model: model,
      task: task,
      standing: standing,
      secret: secret,
    )
    do {
      // Execution is owned by cancellation, never by a catalogue/proof observation clock.
      let reply = try await http.get(request, bytes: bounds.outputBytes)
      guard reply.body.count <= bounds.outputBytes else { throw BackendFailure.responseTooLarge }
      guard (200 ..< 300).contains(reply.status) else { throw BackendFailure.httpError }
      let redaction = BackendRedaction(secrets: [secret].compactMap(\.self))
      return try ProviderResponse.output(reply.body, kind: provider.kind, redaction: redaction)
    } catch let failure as BackendFailure { throw failure
    } catch is CancellationError { throw BackendFailure.cancelled
    } catch { throw BackendFailure.noAnswer }
  }
}
