import CoworkContract
import Foundation

package enum WriteArguments {
  package static func text(
    _ arguments: ReadArguments,
    _ key: String,
    maximum: Int = 65536,
  ) throws -> String {
    guard let text = try arguments.string(key),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !text.contains("\u{0}"),
          text.utf8.count <= maximum
    else { throw ToolFailure(.argumentNotBoundedText, key + " must be nonempty bounded text") }
    return text
  }

  package static func counter(_ arguments: ReadArguments, _ key: String) throws -> Int {
    guard let number = arguments.values[key]?.integer, number > 0, number < Int.max else {
      throw ToolFailure(.argumentNotCounter, key + " must be a positive exact counter")
    }
    return Int(number)
  }

  package static func choice(
    _ arguments: ReadArguments,
    _ key: String,
    allowed: [String],
  ) throws -> String {
    let value = try text(arguments, key)
    guard allowed.contains(value)
    else { throw ToolFailure(
      .argumentNotChoice,
      key + " must be one of " + allowed.joined(separator: ", "),
    )
    }
    return value
  }
}
