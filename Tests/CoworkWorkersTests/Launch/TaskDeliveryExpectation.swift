import CoworkConfig
import CoworkRecords

struct TaskDeliveryExpectation: Sendable {
  let delivery: TaskDelivery
  let state: DispatchState
  let releasesAfterDelivery: Bool
}
