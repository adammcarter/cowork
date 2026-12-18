import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The task becomes the bytes a row's stdin takes, or nothing when the task
/// went into argv.
@Suite("workers.stdin.raw-delivery-feeds-the-exact-bytes")
struct RawDeliveryFeedsTheExactBytesTests {
  let shaper: any StdinShaping = StdinShaper()

  // @use-case:workers.stdin.raw-delivery-feeds-the-exact-bytes#unit-tests.raw-delivery-feeds-the-task-s-bytes-exactly
  @Test(arguments: Hostile.strings)
  func `raw delivery feeds the task's bytes exactly`(task: String) {
    #expect(shaper.shape(task, as: .stdinRaw) == Data(task.utf8))
  }
  // @use-case:end workers.stdin.raw-delivery-feeds-the-exact-bytes#unit-tests.raw-delivery-feeds-the-task-s-bytes-exactly
}
