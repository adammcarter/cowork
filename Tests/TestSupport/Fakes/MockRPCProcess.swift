import CoworkWorkers
import Foundation

/// A JSON-RPC model lister that holds its side of the conversation in order,
/// as the shell script it replaces did: it answers `initialize` only when the
/// launch's stdin asked for it, answers `model/list` only when that is what was
/// written next, and otherwise ends with that script's exit codes. Once it has
/// answered it never ends on its own; it stays until it is stopped.
public actor MockRPCProcess: ProcessHandle, ProcessInputWriting, Changing {
  /// What it says to the `initialize` it was launched with.
  public enum Handshake: Sendable {
    /// A result, and then the listing once it is asked for.
    case accepts
    /// An error carrying a secret, and an exit at the next thing written.
    case refuses
  }

  public nonisolated let changes = Tally()
  public nonisolated let pid: Int32 = 321
  public nonisolated let events: AsyncStream<ProcessEvent>
  /// Everything written to it after its launch stdin, in order.
  public private(set) var inputs: [Data] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var stopped = false {
    didSet { changes.add("changed") }
  }

  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let handshake: Handshake
  private var ended = false

  public init(
    stdin: Data?,
    handshake: Handshake,
  ) {
    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    self.events = events
    self.continuation = continuation
    self.handshake = handshake
    let initialised = String(decoding: stdin ?? Data(), as: UTF8.self)
      .contains(#""method":"initialize""#)
    guard initialised else {
      ended = true
      continuation.yield(.exited(9))
      continuation.finish()
      return
    }
    let reply = switch handshake {
    case .accepts: #"{"id":0,"result":{}}"#
    case .refuses: #"{"id":0,"error":{"message":"secret"}}"#
    }
    continuation.yield(.output(.stdout, Data((reply + "\n").utf8)))
  }

  public func writeInput(_ bytes: Data) async throws(InputFailure) {
    inputs.append(bytes)
    guard !ended else { return }
    guard handshake == .accepts else { return end(with: .exited(99)) }
    guard String(decoding: bytes, as: UTF8.self).contains(#""method":"model/list""#) else {
      return end(with: .exited(8))
    }
    let listing = #"{"method":"notice"}"# + "\n" + #"{"id":1,"result":{"data":[{"id":"a/b"}]}}"#
    continuation.yield(.output(.stdout, Data((listing + "\n").utf8)))
  }

  public func closeInput() async {}

  public func stop(gracePeriod _: Duration) async {
    stopped = true
    end(with: .signalled(SIGTERM))
  }

  private func end(with ending: ProcessEvent) {
    guard !ended else { return }
    ended = true
    continuation.yield(ending)
    continuation.finish()
  }
}
