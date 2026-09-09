import Foundation

struct CatalogueKeys {
  private var bytes: [UInt8]
  private var index = 0
  private var levels: [Set<String>] = []
  static func repeated(_ data: Data) -> Bool {
    var scan = CatalogueKeys(bytes: Array(data))
    return scan.scan()
  }

  private mutating func scan() -> Bool {
    while index < bytes.count {
      switch bytes[index] {
      case 123:
        levels.append([])
        if levels.count > 64 {
          return true
        }
      case 125:
        if !levels.isEmpty {
          levels.removeLast()
        }
      case 34:
        guard let token = string() else { return true }
        if repeatedKey(token) {
          return true
        }
        continue
      default: break
      }
      index += 1
    }
    return false
  }

  private mutating func repeatedKey(_ token: String) -> Bool {
    var next = index
    while next < bytes.count, [
      9,
      10,
      13,
      32,
    ].contains(bytes[next]) {
      next += 1
    }
    guard next < bytes.count, bytes[next] == 58, !levels.isEmpty else { return false }
    return !levels[levels.count - 1].insert(token).inserted
  }

  private mutating func string() -> String? {
    let start = index
    index += 1
    while index < bytes.count {
      if bytes[index] == 92 {
        index += 2
        continue
      }
      if bytes[index] == 34 {
        index += 1
        return try? JSONDecoder().decode(String.self, from: Data(bytes[start ..< index]))
      }
      index += 1
    }
    return nil
  }
}
