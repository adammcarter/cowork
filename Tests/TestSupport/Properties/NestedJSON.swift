import Foundation

/// JSON values nested to an exact depth, for the readers that bound it.
public enum NestedJSON {
  /// `levels` objects, one inside the next.
  public static func objects(_ levels: Int) -> String {
    String(repeating: #"{"a":"#, count: levels) + "1" + String(repeating: "}", count: levels)
  }

  /// `levels` arrays, one inside the next.
  public static func arrays(_ levels: Int) -> String {
    String(repeating: "[", count: levels) + String(repeating: "]", count: levels)
  }

  /// `text` in UTF-16, which Foundation's parsers read without being told.
  /// A string value of U+2200 carries the byte of an ASCII quote.
  public static func utf16(_ text: String) -> Data {
    text.data(using: .utf16LittleEndian) ?? Data()
  }
}
