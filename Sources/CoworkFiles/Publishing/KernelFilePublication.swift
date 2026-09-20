import Darwin
import Foundation

public struct KernelFilePublication: FilePublishing {
  public init() {}

  //: @use-case:files.publishing.a_written_inode_is_published_through_a_held_directory#code
  public func publish(
    _ temporary: String,
    in directory: Int32,
    as name: String,
    exclusively: Bool,
  ) throws {
    let result = exclusively
      ? linkat(directory, temporary, directory, name, 0)
      : renameat(directory, temporary, directory, name)
    guard result == 0 else {
      if exclusively, errno == EEXIST {
        throw CocoaError(.fileWriteFileExists)
      }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }
}
