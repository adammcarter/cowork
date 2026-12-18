import CoworkFailures

/// A task's failure as a note on disk holds it: its word and id, or, in a note
/// written before failures were words, its text, which is never read back.
struct StoredTaskFailure: Decodable {
  /// Nil for a note that held text.
  let said: SaidFailure?

  init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer()
    said = (try? value.decode(String.self)) == nil ? try value.decode(SaidFailure.self) : nil
  }
}
