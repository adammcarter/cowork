/// THE ONE DERIVATION.
///
/// Everything that quotes configuration — a backend listing, a dispatch record's
/// backend fingerprint — names the snapshot it answered from with this. A second
/// derivation would be a second opinion, and a caller comparing two of them would
/// be comparing translations rather than facts.
public enum SnapshotRevision {
  /// The revision of one row, CLI or endpoint, or nil when the snapshot holds
  /// no row by that name.
  public static func of(
    _ name: String,
    in configuration: any ConfigurationDescribing,
    clis: any BackendFingerprinting = backendFingerprinter(),
    providers: any BackendFingerprinting = providerFingerprinter(),
  ) -> String? {
    if configuration.clis[name] != nil {
      return try? clis.fingerprint(name, in: configuration)
    }
    guard configuration.providers[name] != nil else { return nil }
    return try? providers.fingerprint(name, in: configuration)
  }
}
