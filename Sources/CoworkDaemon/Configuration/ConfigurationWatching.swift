import CoworkContract

/// Something that says whether the configuration file on disk is still the
/// one a session was built from.
public protocol ConfigurationWatching: Sendable {
  /// `fingerprint` is the digest of the bytes the session was built from;
  /// nil when nobody digested them, which can only answer `unknown`.
  func standing(against fingerprint: String?) async -> ConfigurationStanding
}
