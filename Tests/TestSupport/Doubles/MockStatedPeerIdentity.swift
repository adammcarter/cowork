import CoworkDaemon
import CoworkTransport
import Darwin
import Foundation

public struct MockStatedPeerIdentity: PeerIdentifying {
  private let result: Result<uid_t, POSIXError>

  public init(_ result: Result<uid_t, POSIXError>) {
    self.result = result
  }

  public func uid(of descriptor: Int32) throws -> uid_t {
    try result.get()
  }
}
