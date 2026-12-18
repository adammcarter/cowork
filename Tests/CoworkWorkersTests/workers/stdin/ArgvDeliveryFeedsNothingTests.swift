import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The task becomes the bytes a row's stdin takes, or nothing when the task
/// went into argv.
@Suite("workers.stdin.argv-delivery-feeds-nothing")
struct ArgvDeliveryFeedsNothingTests {
  let shaper: any StdinShaping = StdinShaper()

  // @use-case:workers.stdin.argv-delivery-feeds-nothing#unit-tests.argv-delivery-feeds-nothing
  @Test func `argv delivery feeds nothing`() {
    #expect(shaper.shape("task", as: .argv) == nil)
  }
  // @use-case:end workers.stdin.argv-delivery-feeds-nothing#unit-tests.argv-delivery-feeds-nothing
}
