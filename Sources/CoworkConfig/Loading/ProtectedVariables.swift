/// Environment variables no row or server may set, because they change how the
/// program itself is found and run rather than what it does.
public enum ProtectedVariables {
  public static let exact: Set<String> = [
    "PATH", "HOME", "SHELL", "USER", "LOGNAME", "TMPDIR", "PWD", "IFS", "ENV", "BASH_ENV",
  ]
  public static let prefixes = ["DYLD_", "LD_"]

  public static func isProtected(_ name: String) -> Bool {
    exact.contains(name) || prefixes.contains { name.hasPrefix($0) }
  }
}
