import CoworkToolKit
import Foundation

extension MCPServer {
  func setLogLevel(_ params: JSON, id: RPCID) async -> JSON {
    guard let raw = params["level"].string, let level = DiagnosticLevel(rawValue: raw) else {
      return RPCReply.error(-32602, "Invalid logging level", id: id.json)
    }
    do { try await introduce() } catch {
      return RPCReply.error(-32001, introductionFailure, id: id.json)
    }
    logLevel = level
    if diagnosticTask == nil {
      diagnosticTask = Task {
        while !Task.isCancelled, !closed {
          for event in await diagnostics.sample() where logLevel?.permits(event.level) == true {
            await send([
              "jsonrpc": "2.0", "method": "notifications/message",
              "params": [
                "logger": .string(logger),
                "level": .string(event.level.rawValue),
                "data": event.data,
              ],
            ])
          }
          do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
      }
    }
    return RPCReply.result([:], id: id.json)
  }
}
