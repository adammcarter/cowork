import CoworkConfig
import Foundation

public protocol ProviderRelaying: Sendable {
  func perform(
    _ provider: any ProviderDescribing,
    model: String,
    task: String,
    standing: String?,
  ) async throws -> Data
}
