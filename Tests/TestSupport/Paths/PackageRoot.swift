import Foundation

/// Where this package lives, and where its build products landed.
///
/// Derived from this file's own path and from the test bundle's location, never
/// from the runner's working directory: `swift test` starts at the package
/// root, Xcode and CI start somewhere else entirely, and a test that assumes
/// the first passes only under the first.
public enum PackageRoot {
  /// The package root: the nearest ancestor of this file holding Package.swift.
  ///
  /// Found rather than counted. A fixed number of `deletingLastPathComponent()`
  /// calls encodes how deep this file happens to sit, and breaks silently the
  /// day it moves — which is the same defect this type exists to remove.
  public static let url: URL = {
    var directory = URL(filePath: #filePath).deletingLastPathComponent()
    while directory.path != "/" {
      let manifest = directory.appending(path: "Package.swift")
      if FileManager.default.fileExists(atPath: manifest.path(percentEncoded: false)) {
        return directory
      }
      directory = directory.deletingLastPathComponent()
    }
    fatalError("PackageRoot: no Package.swift above \(#filePath)")
  }()

  /// An absolute path to a file in `scripts/`, subpath included.
  ///
  /// `scripts/` holds the one thing a person runs — `install.sh` — and
  /// `scripts/tests/` holds everything the gate and this suite drive, so the
  /// directory does not read as a menu of equal choices. Callers say which.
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
