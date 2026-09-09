import CoworkToolKit

package enum RPCID: Hashable, Sendable {
  case string(String)
  case integer(Int64)
  package init?(_ value: JSON) {
    switch value {
    case let .string(text) where text.utf8.count <= 256: self = .string(text)
    case let .integer(number): self = .integer(number)
    default: return nil
    }
  }

  package var json: JSON {
    switch self {
    case let .string(text): .string(text)
    case let .integer(number): .integer(number)
    }
  }

  package static func == (lhs: RPCID, rhs: RPCID) -> Bool {
    switch (lhs, rhs) {
    case let (.string(left), .string(right)): left.utf8.elementsEqual(right.utf8)
    case let (.integer(left), .integer(right)): left == right
    default: false
    }
  }

  package func hash(into hasher: inout Hasher) {
    switch self {
    case let .string(text):
      hasher.combine(0)
      for byte in text.utf8 {
        hasher.combine(byte)
      }
    case let .integer(value):
      hasher.combine(1)
      hasher.combine(value)
    }
  }
}
