import CoworkContract
import CoworkWorkers
import Foundation

enum BackendProgramReading {
  static func read(
    _ process: any ProcessHandle,
    mode: BackendProgramMode,
    limit: Int,
  ) async throws -> BackendProgramResult {
    var output = Data()
    var count = 0
    var rpc = BackendRPC()
    for await event in process.events {
      try Task.checkCancellation()
      switch event {
      case let .output(stream, data):
        guard data.count <= limit - count else { throw BackendFailure.responseTooLarge }
        count += data.count
        guard stream == .stdout else { continue }
        if mode == .rpc {
          if let reply = try await rpcReply(data, state: &rpc, process: process) {
            return BackendProgramResult(output: reply, ending: "answered")
          }
        } else {
          output.append(data)
        }
      case let .exited(code):
        guard mode != .rpc else { throw BackendFailure.noAnswer }
        return BackendProgramResult(output: output, ending: "exit:\(code)")
      case let .signalled(signal):
        guard mode != .rpc else { throw BackendFailure.noAnswer }
        return BackendProgramResult(output: output, ending: "signal:\(signal)")
      }
    }
    try Task.checkCancellation()
    throw BackendFailure.noAnswer
  }

  private static func rpcReply(
    _ data: Data,
    state: inout BackendRPC,
    process: any ProcessHandle,
  ) async throws -> Data? {
    if let reply = try state.accept(data) {
      return reply
    }
    guard state.shouldAsk else { return nil }
    guard let input = process as? any ProcessInputWriting else { throw BackendFailure.noAnswer }
    try await input.writeInput(BackendRPC.listing)
    state.asked()
    return try state.accept(Data())
  }
}
