import CoworkConfig
import Foundation

/// Shapes the task into the bytes a row's stdin takes.
public protocol StdinShaping: Sendable {
  func shape(_ task: String, as delivery: TaskDelivery) -> Data?
}
