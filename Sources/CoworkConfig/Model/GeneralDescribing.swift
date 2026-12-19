import CoworkContract

/// `[general]`.
public protocol GeneralDescribing: Sendable {
  var attachment: Attachment { get }
  /// The environment variables a session's label is read from, first stated wins.
  var sessionLabels: [String] { get }
}

public extension GeneralDescribing {
  var sessionLabels: [String] {
    []
  }
}
