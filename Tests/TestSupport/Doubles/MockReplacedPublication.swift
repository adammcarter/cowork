import CoworkFiles
import Darwin
import Foundation

/// Substitutes the published leaf at the exact return from the rename syscall seam.
public struct MockReplacedPublication: FilePublishing {
  private let victim: String

  public init(victim: String) {
    self.victim = victim
  }

  public func publish(
    _ temporary: String,
    in directory: Int32,
    as name: String,
    exclusively: Bool,
  ) throws {
    try KernelFilePublication().publish(
      temporary,
      in: directory,
      as: name,
      exclusively: exclusively,
    )
    guard renameat(directory, name, directory, "written") == 0,
          symlinkat(victim, directory, name) == 0 else { throw POSIXError(.EIO) }
  }
}
