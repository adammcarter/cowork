import CoworkDaemon
import CoworkMCP
import CoworkToolKit

extension ToolSession {
  func introduce() async throws {
    let greeting = try await daemon.attach(hello)
    guard case .serving = greeting else { throw ToolFailure(message: greeting.plainWords) }
  }

  func close() async {
    await daemon.close()
  }
}
