import Darwin

public struct KernelLockAttempt: LockAttempting {
  public init() {}

  //: @use-case:files.locking.one_exclusive_attempt_never_blocks#code
  public func exclusive(_ descriptor: Int32) -> Int32? {
    flock(descriptor, LOCK_EX | LOCK_NB) == 0 ? nil : errno
  }
}
