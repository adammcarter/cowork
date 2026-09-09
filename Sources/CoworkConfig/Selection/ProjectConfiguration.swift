import Darwin
import Foundation

public enum ProjectConfiguration {
  /// Reads exactly this project's file. Only ENOENT means no selection.
  public static func read(
    root: String,
    configuration: any ConfigurationDescribing,
  ) throws -> any ConfigurationDescribing {
    let path = (root as NSString).appendingPathComponent("cowork.toml")
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else {
      if errno == ENOENT {
        return configuration
      }
      throw RouteFailure.invalidSelection
    }
    defer { close(descriptor) }
    var status = stat()
    guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
          status.st_size <= 65536 else { throw RouteFailure.invalidSelection }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    do {
      let bytes = try handle.read(upToCount: 65537) ?? Data()
      guard bytes.count <= 65536,
            let text = String(data: bytes, encoding: .utf8)
      else { throw RouteFailure.invalidSelection }
      return try ProjectSelection().apply(TOMLDocumentReader().read(text), to: configuration)
    } catch { throw RouteFailure.invalidSelection }
  }
}
