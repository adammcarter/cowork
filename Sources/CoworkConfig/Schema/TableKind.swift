/// How many of a table there may be.
public enum TableKind: Equatable, Sendable {
  /// Exactly one table of this name: `[general]`.
  case single
  /// Any number, each named by the user: `[provider.nvidia]`, `[cli.claude]`.
  case keyed
}
