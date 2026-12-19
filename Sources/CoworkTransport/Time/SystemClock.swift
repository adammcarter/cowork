import Foundation

/// `WallClock` on the machine's own calendar.
public struct SystemClock: WallClock {
  public init() {}

  public var date: Date {
    Date()
  }
}
