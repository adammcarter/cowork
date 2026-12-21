import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#describing
extension Implementation {
  /// The identity a host describes, read whole so every field it states —
  /// title, description, website and icons as much as name and version —
  /// reaches discovery and the `_meta` of every result.
  ///
  /// A description the SDK cannot read still names the server, by the name and
  /// version it states, rather than leaving the session without an identity.
  init(describing info: JSON) {
    if let bytes = try? info.bytes(),
       let described = try? JSONDecoder().decode(Implementation.self, from: Data(bytes))
    {
      self = described
      return
    }
    self.init(
      name: info["name"].string ?? "cowork",
      version: info["version"].string ?? "",
    )
  }
}

// @use-case:end tools.sdk-session.discovery-describes-cowork-beyond-its-name-and-version#describing
