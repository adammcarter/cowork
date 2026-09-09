/// Request transformations edit a value copy; unmentioned fields survive by construction.
public protocol RequestCopying: Sendable {}

public extension RequestCopying {
  func updating(_ change: (inout Self) -> Void) -> Self {
    var copy = self
    change(&copy)
    return copy
  }
}
