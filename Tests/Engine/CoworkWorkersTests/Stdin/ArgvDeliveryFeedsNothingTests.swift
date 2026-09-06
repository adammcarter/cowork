//: @use-case:workers.stdin.argv_delivery_feeds_nothing
import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The task becomes the bytes a row's stdin takes, or nothing when the task
/// went into argv.
@Suite("workers.stdin.argv_delivery_feeds_nothing")
struct ArgvDeliveryFeedsNothingTests {
  let shaper: any StdinShaping = StdinShaper()

  @Test func `argv delivery feeds nothing`() {
    #expect(shaper.shape("task", as: .argv) == nil)
  }
}

//: @use-case:end workers.stdin.argv_delivery_feeds_nothing
