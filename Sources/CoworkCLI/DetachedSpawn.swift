import Darwin

/// Inherit the parent's process group so Detacher can take a fresh session.
/// Foundation Process makes a group leader, which cannot call setsid.
struct DetachedSpawn {
  func start(
    executable: String,
    arguments: [String],
    environment: [String: String],
    log: String,
  ) throws -> Int32 {
    var actions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    try checked(posix_spawn_file_actions_init(&actions))
    defer { posix_spawn_file_actions_destroy(&actions) }
    try checked(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    try checked(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)))
    try checked(posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0))
    try checked(posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0))
    try checked(posix_spawn_file_actions_addopen(
      &actions,
      2,
      log,
      O_WRONLY | O_APPEND | O_NOFOLLOW,
      0,
    ))
    let argv = ([executable] + arguments).map { strdup($0) } + [nil]
    let envp = environment.sorted(by: { $0.key < $1.key })
      .map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      for pointer in argv + envp {
        free(pointer)
      }
    }
    var pid: Int32 = 0
    let result = argv.withUnsafeBufferPointer { args in
      envp.withUnsafeBufferPointer { env in
        posix_spawn(
          &pid,
          executable,
          &actions,
          &attributes,
          UnsafeMutablePointer(mutating: args.baseAddress),
          UnsafeMutablePointer(mutating: env.baseAddress),
        )
      }
    }
    try checked(result)
    return pid
  }

  private func checked(_ code: Int32) throws {
    guard code == 0 else {
      throw BinaryFailure(message: "cowork: spawn errno \(code)", status: 74)
    }
  }
}
