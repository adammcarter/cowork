import CoworkContract
import CoworkTransport
import Foundation

actor DaemonClient: DaemonCalling, LinkEnding {
  private let preservingGreeting: Bool
  private let channel: any ByteChannel
  private let wire: ConnectionWire
  private var reader: Task<Void, Never>?
  private var greeting: CheckedContinuation<Greeting, any Error>?
  private var pending: [String: CheckedContinuation<RegistryResult, any Error>] = [:]
  private var attached = false
  private var closed = false
  private var gone = false
  private var end = LinkEnd.lost
  private var endings: [CheckedContinuation<LinkEnd, Never>] = []

  init(channel: any ByteChannel, preservingGreeting: Bool) {
    self.preservingGreeting = preservingGreeting
    self.channel = channel
    wire = ConnectionWire(over: channel)
  }

  func attach(_ hello: SessionHello) async throws -> Greeting {
    guard reader == nil, !closed else { throw WireFault.theWireHasBeenLetGo }
    reader = Task { await self.read() }
    return try await withCheckedThrowingContinuation { continuation in
      greeting = continuation
      Task {
        do { try await wire.send(WireCoder().encode(hello)) } catch { await self.fail() }
      }
    }
  }

  func call(_ ask: SessionAsk) async throws -> RegistryResult {
    guard attached, !closed, let id = RequestKey.of(ask), pending[id] == nil else {
      throw WireFault.theWireHasBeenLetGo
    }
    try Task.checkCancellation()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        pending[id] = continuation
        Task {
          // A send that failed is a broken wire, never a cancellation: a
          // caller must not read it as having been asked to stop.
          do { try await wire.send(WireCoder().encode(ask)) } catch {
            self.reject(id, with: error as? WireFault ?? .theFarEndHasGone)
          }
        }
      }
    } onCancel: {
      Task { await self.reject(id) }
    }
  }

  func ended() async -> LinkEnd {
    guard !gone else { return end }
    return await withCheckedContinuation { endings.append($0) }
  }

  func close() async {
    guard !closed else { return }
    closed = true
    await fail()
    reader?.cancel()
    await channel.letGo()
    await reader?.value
    reader = nil
  }

  private func reject(_ id: String, with error: any Error = CancellationError()) {
    pending.removeValue(forKey: id)?.resume(throwing: error)
  }

  private func fail() async {
    attached = false
    gone = true
    let ending = endings
    endings.removeAll()
    for continuation in ending {
      continuation.resume(returning: end)
    }
    greeting?.resume(throwing: WireFault.theFarEndHasGone)
    greeting = nil
    let waiting = pending
    pending.removeAll()
    for continuation in waiting.values {
      continuation.resume(throwing: WireFault.theFarEndHasGone)
    }
  }

  private func read() async {
    var frames = LineFrames()
    for await bytes in await channel.bytes() {
      for frame in frames.take(bytes) {
        guard case let .message(line) = frame else { await fail()
          return
        }
        do { try receive(line) } catch { await fail()
          return
        }
      }
    }
    await fail()
  }

  private func receive(_ line: String) throws {
    if let greeting {
      let answer = try WireCoder().decode(Greeting.self, from: line)
      self.greeting = nil
      if case .serving = answer {
        attached = true
      } else if !preservingGreeting {
        greeting.resume(throwing: GreetingRefusal(greeting: answer))
        return
      }
      greeting.resume(returning: answer)
    } else if let answer = try? WireCoder().decode(SessionAnswer.self, from: line) {
      pending.removeValue(forKey: answer.request)?.resume(returning: answer.result)
    } else {
      // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#heard
      // A served daemon greets again only to say it is leaving on purpose: the
      // end that follows is a stop, not a loss.
      guard case .leaving = try WireCoder().decode(Greeting.self, from: line) else {
        throw WireFault.theFarEndHasGone
      }
      end = .leftOnPurpose
      // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#heard
    }
  }
}

/// A client for one connection to the daemon, over `channel`.
public func daemonClient(
  over channel: any ByteChannel,
  preservingGreeting: Bool = false,
) -> any DaemonLink {
  DaemonClient(channel: channel, preservingGreeting: preservingGreeting)
}
