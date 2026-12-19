import CoworkConfig

/// What one attached session is served under: the configuration it was built
/// from, and the digest of the bytes that configuration was read from.
struct SessionSnapshot: Sendable {
  let source: any ConfigurationDescribing
  /// Nil when nobody could digest the bytes, which can only answer unknown.
  let builtFrom: String?
  /// Said on the greeting when the source is the last good, not today's file.
  let note: String?
}
