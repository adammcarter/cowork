import CoworkConfig
import CoworkFiles
import Foundation

// @use-case:workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#variables
/// The variables an isolation sets once it has a home: its own variable names
/// the home, and each further variable names a private directory of its own
/// inside it, so every one lives, is inherited and is removed with the home.
enum IsolatedVariables {
  static func variables(
    _ isolation: any IsolationDescribing,
    home: String,
  ) throws -> [String: String] {
    var variables = [isolation.variable: home]
    for variable in isolation.also {
      let directory = URL(filePath: home).appending(path: "." + variable)
      // Made private when new; a continuation's home already holds it.
      try FilePermissions.createDirectories(at: directory)
      variables[variable] = directory.path
    }
    return variables
  }

  /// Whether every variable the isolation sets is one cowork may set.
  static func areSettable(_ isolation: any IsolationDescribing) -> Bool {
    ([isolation.variable] + isolation.also).allSatisfy {
      EnvironmentVariableName.isValid($0) && !ProtectedVariables.isProtected($0)
    }
  }
}

// @use-case:end workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#variables
