import CoworkContract

/// `[general]`, as loaded.
public struct General: GeneralDescribing {
  public let attachment: Attachment
  public let sessionLabels: [String]

  public init(
    attachment: Attachment,
    sessionLabels: [String] = [],
  ) {
    self.attachment = attachment
    self.sessionLabels = sessionLabels
  }
}
