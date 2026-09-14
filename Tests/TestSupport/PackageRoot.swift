import Foundation

/// Where this package lives, and where its build products landed.
///
/// Derived from this file's own path and from the test bundle's location, never
/// from the runner's working directory: `swift test` starts at the package
/// root, Xcode and CI start somewhere else entirely, and a test that assumes
/// the first passes only under the first.
public enum PackageRoot {
  /// The package root, from this file at `Tests/TestSupport/PackageRoot.swift`.
  public static let url = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

  /// An absolute path to a file in `scripts/`.
  public static func script(_ name: String) -> String {
    url.appending(path: "scripts").appending(path: name).path(percentEncoded: false)
  }

  /// An absolute path to a file under `Tests/`, for a fixture that sits beside
  /// the suite that uses it rather than in `scripts/`.
  public static func testFile(_ path: String) -> String {
    url.appending(path: "Tests").appending(path: path).path(percentEncoded: false)
  }

  /// An absolute path to a built executable, or nil if it has not been built.
  ///
  /// The test bundle's own directory comes first: that is where every build
  /// system puts the products it built alongside the tests. The SwiftPM paths
  /// follow for a `swift build` that left them under `.build`.
  public static func product(_ name: String) -> String? {
    let beside = Bundle(for: BundleAnchor.self).bundleURL.deletingLastPathComponent()
    return [
      beside.appending(path: name),
      url.appending(path: ".build/out/Products/Debug").appending(path: name),
      url.appending(path: ".build/debug").appending(path: name),
    ]
    .map { $0.path(percentEncoded: false) }
    .first { FileManager.default.isExecutableFile(atPath: $0) }
  }
}
