import Darwin
import Foundation

public struct KernelFileStatus: FileStatusReading {
  public init() {}

  public func status(of descriptor: Int32) throws -> stat {
    var value = stat()
    guard fstat(descriptor, &value) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return value
  }
}
