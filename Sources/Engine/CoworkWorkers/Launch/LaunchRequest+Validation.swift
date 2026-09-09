import CoworkConfig
import Foundation

public extension LaunchRequest {
  func attachment(in configuration: any ConfigurationDescribing, row: String) -> Attachment {
    workers ?? configuration.clis[row]?.attachment ?? configuration.general.attachment
  }

  func validateTags() throws(LaunchRefusal) {
    var seen: [String] = []
    for tag in tags ?? [] {
      guard tag.utf8.count <= 80 else { throw .invalidChoice("tagTooLong") }
      guard !tag.contains("\u{0}"),
            !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        throw .invalidChoice("blankTag")
      }
      guard !seen.contains(where: { $0.utf8.elementsEqual(tag.utf8) }) else {
        throw .invalidChoice("duplicateTag")
      }
      seen.append(tag)
    }
  }

  func validateChoices(in configuration: any ConfigurationDescribing, row: String)
    throws(LaunchRefusal)
  {
    try validateTags()
    if attachment(in: configuration, row: row) == .detached, conversation != nil {
      throw .invalidChoice("detachedConversation")
    }
    try teardown?.validate(provisioned: provisionWorkspace == true || inheritedWorkspace != nil)
  }
}
