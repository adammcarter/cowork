import CoworkRecords
import Darwin
import Foundation

/// Spawn attributes create the new session atomically before the executable runs.
struct DetachedSpawn {
  func start(_ spec: ProcessSpec, streams: KernelStreams) throws -> Int32 {
    var actions: posix_spawn_file_actions_t?
    try check(posix_spawn_file_actions_init(&actions))
    defer { posix_spawn_file_actions_destroy(&actions) }
    for (handle, destination) in [
      (streams.input, Int32(0)),
      (streams.output, Int32(1)),
      (streams.errors, Int32(2)),
    ] {
      try check(posix_spawn_file_actions_adddup2(&actions, handle.fileDescriptor, destination))
    }
    if let directory = spec.workingDirectory {
      try check(posix_spawn_file_actions_addchdir_np(&actions, directory))
    }
    var attributes: posix_spawnattr_t?
    try check(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    try configure(&attributes)
    let arguments = ([spec.executable] + spec.arguments).map { strdup($0) } + [nil]
    let environment = spec.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      for pointer in arguments {
        free(pointer)
      }
      for pointer in environment {
        free(pointer)
      }
    }
    var pid: Int32 = 0
    try check(posix_spawn(&pid, spec.executable, &actions, &attributes, arguments, environment))
    return pid
  }

  private func configure(_ attributes: inout posix_spawnattr_t?) throws {
    var empty = sigset_t()
    var every = sigset_t()
    sigemptyset(&empty)
    sigfillset(&every)
    try check(posix_spawnattr_setsigmask(&attributes, &empty))
    try check(posix_spawnattr_setsigdefault(&attributes, &every))
    try check(posix_spawnattr_setflags(
      &attributes,
      Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID
        | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF),
    ))
  }

  private func check(_ result: Int32) throws {
    guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
  }
}
