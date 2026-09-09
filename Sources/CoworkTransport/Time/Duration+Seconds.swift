public extension Duration {
  /// Whole and fractional seconds as one number, for arithmetic against dates.
  /// `components` splits a duration in two, and every caller here wants it
  /// whole.
  var inSeconds: Double {
    Double(components.seconds) + Double(components.attoseconds) / 1e18
  }
}
