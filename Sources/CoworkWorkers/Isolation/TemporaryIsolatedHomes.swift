import CoworkConfig
import CoworkFiles
import Foundation

// @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#homes
/// One private directory under scratch per run, holding the seed and the
/// further variables' directories, removed when the run ends.
struct TemporaryIsolatedHomes: ThrowawayHomeProviding {
  let scratch: URL

  func withHomes<Value: Sendable>(
    for isolation: any IsolationDescribing,
    _ body: ([String: String]) async throws -> Value,
  ) async throws -> Value {
    guard IsolatedVariables.areSettable(isolation) else {
      throw LaunchRefusal.choice(.isolation(.invalidVariable))
    }
    let seed = try isolation.seed.isEmpty ? nil : IsolationSeed(isolation.seed)
    let home = scratch.appending(path: "cowork-home-\(UUID().uuidString)")
    try FilePermissions.createDirectory(at: home)
    defer { try? FileManager.default.removeItem(at: home) }
    try seed?.write(into: home)
    return try await body(IsolatedVariables.variables(isolation, home: home.path))
  }
}

// @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#homes
