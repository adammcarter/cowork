import CoworkToolKit

package protocol SessionConnecting: Sendable {
  func introduce() async throws
  func close() async
}
