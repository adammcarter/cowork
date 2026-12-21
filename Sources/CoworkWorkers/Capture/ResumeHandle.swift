/// What a stream may name as the handle a later run resumes.
package enum ResumeHandle {
  /// It starts with an ASCII letter or digit, so the program it is handed to
  /// reads it as a value and never as an option. The rest is the worker's own.
  package static func isUsable(_ handle: String) -> Bool {
    guard let first = handle.utf8.first else { return false }
    switch first {
    case UInt8(ascii: "a") ... UInt8(ascii: "z"),
         UInt8(ascii: "A") ... UInt8(ascii: "Z"),
         UInt8(ascii: "0") ... UInt8(ascii: "9"): return true
    default: return false
    }
  }
}
