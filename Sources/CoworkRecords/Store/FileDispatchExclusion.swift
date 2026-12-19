import CoworkContract
import CoworkFiles
import Darwin
import Foundation

/// Separate opens contend in the kernel, including opens in another process.
/// The lock inode outlives record removal; unlinking a held lock splits exclusion.
struct FileDispatchExclusion: DispatchExcluding {
  let root: URL
  let attempting: any LockAttempting
  let inspecting: any FileStatusReading
  let clock: any Clock<Duration>
  let wait: Duration

  init(
    root: URL,
    attempting: any LockAttempting = KernelLockAttempt(),
    inspecting: any FileStatusReading = KernelFileStatus(),
    clock: any Clock<Duration>,
    wait: Duration = .seconds(5),
  ) {
    self.root = root
    self.attempting = attempting
    self.inspecting = inspecting
    self.clock = clock
    self.wait = wait
  }

  func take(_ id: DispatchID) async throws(RecordStoreFailure) -> any DispatchLockHolding {
    try LegacyRecordRoot(root: root).requireNative(for: id)
    let clock = clock
    return try await take(id, on: clock)
  }

  private func take<C: Clock>(
    _ id: DispatchID,
    on clock: C,
  ) async throws(RecordStoreFailure) -> any DispatchLockHolding
    where C.Duration == Duration
  {
    let deadline = clock.now.advanced(by: wait)
    let path = root.appending(path: "dispatches/.locks/\(id.value).lock").path
    let descriptor: Int32
    do {
      descriptor = try SecureLockFile(path: path, inspecting: inspecting).open()
    } catch { throw .unwritable(id, "\(error)") }
    var transferred = false
    defer {
      if !transferred {
        close(descriptor)
      }
    }
    var contended = false
    while true {
      if Task.isCancelled {
        throw .unwritable(id, "cancelled waiting for \(path)")
      }
      if contended, clock.now >= deadline {
        throw .unwritable(id, "dispatch \(id.value) waited \(wait) for record lock \(path)")
      }
      guard let failure = attempting.exclusive(descriptor) else {
        transferred = true
        return FileDispatchLock(descriptor: descriptor)
      }
      guard failure == EWOULDBLOCK else {
        throw .unwritable(id, "flock errno \(failure) at \(path)")
      }
      contended = true
      do {
        try await clock.sleep(
          until: min(deadline, clock.now.advanced(by: .milliseconds(2))),
          tolerance: nil,
        )
      } catch {
        throw .unwritable(id, "cancelled waiting for record lock \(path)")
      }
    }
  }
}
