import CoworkToolKit
import CoworkTools

struct MonitorEvents: Sendable {
  let output: any MonitorWriting
  let json: Bool
  let start: ContinuousClock.Instant

  func emit(_ value: JSON) async throws {
    var fields = value.object ?? [:]
    let elapsed = start.duration(to: ContinuousClock().now).components
    fields["t"] = .number(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    let bytes = try JSON.object(fields).bytes()
    try await output.line((json ? "" : "monitor: ") + String(decoding: bytes, as: UTF8.self))
  }
}
