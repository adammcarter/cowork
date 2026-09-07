import Darwin

/// Whether a debugger is attached to this process.
///
/// A test that sends the process a real signal proves the real watcher — but
/// under a debugger the signal is the debugger's to catch first, and it stops
/// the run on "Thread 1: signal SIGTERM" whatever the process would have done
/// with it. Such a test steps aside under a debugger and says so; the fake
/// adopter proves the rule either way.
public enum Debugger {
  public static var isAttached: Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0 else { return false }
    return info.kp_proc.p_flag & P_TRACED != 0
  }
}
