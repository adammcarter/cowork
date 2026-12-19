import CoworkConfig
import CoworkContract
import CoworkRecords

struct TaskDeliveryExpectation: Sendable {
  let delivery: TaskDelivery
  let state: DispatchState
}
