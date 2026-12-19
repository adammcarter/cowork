import CoworkContract
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Synchronization

/// Decode each observed output frame once; polling must not reparse an entire load run.
public final class ToolMessageCache: Sendable {
  private struct State {
    var consumed = 0
    var frames = LineFrames()
    var messages: [JSON] = []
  }

  private let state = Mutex(State())
  public init() {}
  public func read(_ bytes: [UInt8]) -> [JSON] {
    state.withLock { state in
      if bytes.count > state.consumed {
        let frames = state.frames.take(bytes[state.consumed...])
        state.consumed = bytes.count
        for frame in frames {
          if case let .message(text) = frame,
             let value = try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))
          {
            state.messages.append(value)
          }
        }
      }
      return state.messages
    }
  }
}
