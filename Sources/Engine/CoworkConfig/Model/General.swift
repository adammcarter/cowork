/// `[general]`, as loaded.
public struct General: GeneralDescribing {
  public let attachment: Attachment
  public init(attachment: Attachment) {
    self.attachment = attachment
  }
}
