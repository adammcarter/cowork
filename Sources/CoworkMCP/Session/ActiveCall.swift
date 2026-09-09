import CoworkToolKit
import Foundation

struct ActiveCall {
  let generation: UUID
  let task: Task<JSON?, Never>
  let method: String
}
