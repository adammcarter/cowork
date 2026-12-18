import Darwin

/// One NOTE_EXIT knote on the readiness queue, reported by the queue's loop.
struct KernelProcessExits: ProcessExitWatching {
  let queue: Int32

  /// ESRCH means it exited before registration; no exit status can be recovered.
  func watch(
    _ pid: Int32,
    as registration: UInt64,
  ) -> Ready? {
    var event = kevent64_s(
      ident: UInt64(pid),
      filter: Int16(EVFILT_PROC),
      flags: UInt16(EV_ADD | EV_ENABLE | EV_ONESHOT),
      fflags: NOTE_EXIT | UInt32(NOTE_EXITSTATUS),
      data: 0,
      udata: registration,
      ext: (0, 0),
    )
    guard kevent64(queue, &event, 1, nil, 0, 0, nil) < 0 else { return nil }
    return errno == ESRCH ? .exited(status: nil) : .abandoned
  }
}
