/// One nonblocking exclusive flock attempt: nil on success, otherwise its errno.
public protocol LockAttempting: Sendable {
  func exclusive(_ descriptor: Int32) -> Int32?
}
