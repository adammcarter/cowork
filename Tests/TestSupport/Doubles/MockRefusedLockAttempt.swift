import CoworkFiles

public struct MockRefusedLockAttempt: LockAttempting {
  private let code: Int32

  public init(_ code: Int32) {
    self.code = code
  }

  public func exclusive(_ descriptor: Int32) -> Int32? {
    code
  }
}
