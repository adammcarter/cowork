import CoworkContract

/// A daemon answer that was not the one a tool asked for, carried out of the
/// tool's work to the refuse step, which renders it. It holds only what
/// crossed the socket: a word and an id, never text.
struct DaemonAnswered: Error {
  let result: RegistryResult
}
