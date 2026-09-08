/// The spelling shared by configured environments and dispatch overrides.
public enum EnvironmentVariableName {
  public static func isValid(_ name: String) -> Bool {
    name.wholeMatch(of: /[A-Z_][A-Z0-9_]*/) != nil
  }
}
