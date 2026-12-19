/// Why a credential source could not be consulted at all. None of these is
/// the word for a name nobody set; that is a nil answer, not a fault.
public enum CredentialSourceFault: Error, Equatable, Sendable {
  /// The file exists but is not trusted: wrong owner, mode, type, or a link.
  case untrusted(path: String, reason: String)
  /// The file is larger than the reader will take.
  case tooLarge(path: String, bytes: Int, ceiling: Int)
  /// The file could not be read; the system's words, never its bytes.
  case unreadable(path: String, reason: String)
  /// A line is not NAME=value. The line number and the kind of fault, never
  /// a byte of the file.
  case malformed(path: String, line: Int, fault: String)
}
