import Foundation

/// SCHEME, HOST AND PORT — and nothing else a configured URL carries.
///
/// A path, a query or a fragment is where a secret-shaped value sits when
/// somebody has put one in a URL, and none of the three tells a caller anything
/// about reachability that the authority does not. Userinfo is refused at load
/// and cannot arrive here; what still can, and must still stop, is a value under
/// a query name the reader admits.
public enum EndpointDisplay {
  /// The authority of `url`, or nil when it does not parse as one.
  public static func of(_ url: String) -> String? {
    guard let parsed = URL(string: url), let scheme = parsed.scheme, let host = parsed.host
    else { return nil }
    guard let port = parsed.port else { return scheme + "://" + host }
    return scheme + "://" + host + ":" + String(port)
  }
}
