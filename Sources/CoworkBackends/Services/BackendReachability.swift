import CoworkConfig
import CoworkContract
import Foundation

extension BackendServices {
  /// One fresh observation per named endpoint, all at once.
  ///
  /// Concurrent because the alternative charges a caller the SUM of the bounds:
  /// three endpoints, one of them hanging, and a serial listing waits nine
  /// seconds to say two things it already knew. Nothing here is cached — a
  /// listing that served yesterday's probe would be claiming an observation it
  /// did not make.
  func reachability(
    _ configuration: any ConfigurationDescribing,
    endpoints: [String],
  ) async -> [String: EndpointObservation] {
    await withTaskGroup(of: (String, EndpointObservation).self) { group in
      for name in endpoints {
        guard let row = configuration.providers[name] else { continue }
        group.addTask { await (name, self.observe(row)) }
      }
      var found: [String: EndpointObservation] = [:]
      for await (name, observation) in group {
        found[name] = observation
      }
      return found
    }
  }

  /// One endpoint. Everything that stops the probe before transport is answered
  /// without contacting anything, so a row nobody could have reached says it was
  /// never asked rather than that it failed.
  private func observe(_ row: any ProviderDescribing) async -> EndpointObservation {
    let display = EndpointDisplay.of(row.baseURL)
    guard let path = row.modelsPath else {
      return EndpointObservation(
        reachability: .notProbed, stop: .noModelsPath, endpoint: display,
      )
    }
    let secret: String?
    do {
      secret = try secrets.resolve(row.credential)
    } catch {
      return EndpointObservation(
        reachability: .notProbed,
        stop: .credentialMissing,
        endpoint: display,
        credentialReference: row.credential.map { "env:" + $0.variable },
      )
    }
    guard let request = BackendServices.probeRequest(row, path: path, secret: secret) else {
      return EndpointObservation(
        reachability: .notProbed, stop: .noModelsPath, endpoint: display,
      )
    }
    // The bound is enforced HERE as well as passed down. A probe is allowed to
    // be slow; it is not allowed to hold a listing open, and a boundary that
    // trusts the thing on the other side of it to stop is not a bound.
    let reach: EndpointReach
    do {
      reach = try await BackendDeadline.run(clock: clock, within: bounds.probeTime) {
        await probes.probe(request, within: bounds.probeTime)
      }
    } catch {
      reach = .stopped(.timeout)
    }
    // The time is taken AFTER the probe, so it timestamps the observation rather
    // than the intention to make one.
    let observedAt = Date()
    switch reach {
    case let .answered(status):
      return EndpointObservation(
        reachability: .reachable, status: status, observedAt: observedAt, endpoint: display,
      )
    case let .stopped(stop):
      return EndpointObservation(
        reachability: .unreachable, stop: stop, observedAt: observedAt, endpoint: display,
      )
    }
  }

  /// ONE GET, no body, and an Authorization header only where the row declares a
  /// credential. A probe that sent anything else would be a dispatch wearing a
  /// listing's clothes.
  static func probeRequest(
    _ row: any ProviderDescribing,
    path: String,
    secret: String?,
  ) -> URLRequest? {
    let base = row.baseURL.hasSuffix("/") ? String(row.baseURL.dropLast()) : row.baseURL
    let leaf = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard let url = URL(string: base + "/" + leaf), ["https", "http"].contains(url.scheme),
          url.host != nil, url.user == nil, url.password == nil
    else { return nil }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
    request.httpMethod = "GET"
    request.httpBody = nil
    if let secret {
      request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
    }
    return request
  }
}
