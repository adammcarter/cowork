import Darwin
import Foundation

public struct KernelPeerIdentity: PeerIdentifying {
  public init() {}

  public func uid(of descriptor: Int32) throws -> uid_t {
    var credentials = xucred()
    var size = socklen_t(MemoryLayout<xucred>.size)
    guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &size) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    guard size == MemoryLayout<xucred>.size, credentials.cr_version == XUCRED_VERSION else {
      throw POSIXError(.EINVAL)
    }
    return credentials.cr_uid
  }
}
