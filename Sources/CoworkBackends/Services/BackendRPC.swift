import CoreFoundation
import CoworkContract
import CoworkTransport
import Foundation

/// One acknowledged initialize before a model/list. No pagination is silently discarded.
struct BackendRPC {
  static let initialize =
    Data(((#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"clientInfo":{"n"# +
        #"ame":"cowork","title":"cowork","version":"1"}}}"#) + "\n").utf8)
  static let listing = Data((#"{"jsonrpc":"2.0","id":1,"method":"model/list","params":{}}"# + "\n")
    .utf8)
  private var pending = Data()
  private var initialized = false
  private(set) var shouldAsk = false

  mutating func accept(_ data: Data) throws -> Data? {
    pending.append(data)
    while let end = pending.firstIndex(of: 10) {
      let line = Data(pending[..<end])
      pending.removeSubrange(...end)
      guard JSONNesting.isWithinBound(line),
            let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let id = object["id"] as? NSNumber,
            CFGetTypeID(id) != CFBooleanGetTypeID(), id == NSNumber(value: initialized ? 1 : 0)
      else { continue }
      guard !CatalogueKeys.repeated(line) else { throw BackendFailure.malformedBody }
      guard object["error"] == nil, object["result"] is [String: Any]
      else { throw BackendFailure.noAnswer }
      if initialized {
        return line
      }
      initialized = true
      shouldAsk = true
      // Return to the caller so it writes the question before consuming another reply.
      return nil
    }
    return nil
  }

  mutating func asked() {
    shouldAsk = false
  }
}
