/// How many seeded cases a test runs, named for where it runs.
///
/// A seed is an argument, so a failure names the one that reproduces it. The
/// counts are the budget: enough on every gate to catch a rule that is wrong,
/// far more in the opt-in soak to catch one that is wrong rarely.
public enum Seeds {
  /// Property tests on every gate: a rule holds for two hundred random shapes.
  public static let property: [UInt64] = Array(1 ... 200)
  /// Fuzz on every gate: three hundred corruptions, fast enough not to notice.
  public static let fuzz: [UInt64] = Array(1 ... 300)
  /// Fuzz per fixture file, where the count multiplies by the corpus.
  public static let fuzzPerFile: [UInt64] = Array(1 ... 100)
  /// Truncations per fixture file.
  public static let truncationsPerFile: [UInt64] = Array(1 ... 50)
  /// The opt-in soak: twenty thousand inputs, seconds rather than milliseconds.
  public static let soak: [UInt64] = Array(1 ... 20000)
  /// More property shapes for the soak, disjoint from the gate's so they add.
  public static let propertySoak: [UInt64] = Array(201 ... 2200)
}
