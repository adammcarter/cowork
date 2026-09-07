import CoworkConfig
import Foundation

/// `ConfigurationReading` on the file itself: read the bytes, turn them into a
/// document, load the document. Parsed as well as read, because a file that
/// walks and opens but will not load is exactly the edit this exists to catch,
/// and finding that out later would be finding it out after the daemon had
/// already replaced what six sessions are running under.
public struct ConfigurationFile: ConfigurationReading {
  private let path: String
  private let documents: any DocumentReading
  private let loader: any ConfigurationLoading

  public init(
    at path: String,
    documents: any DocumentReading = TOMLDocumentReader(),
    loader: any ConfigurationLoading = V1Loader(),
  ) {
    self.path = path
    self.documents = documents
    self.loader = loader
  }

  public func read() throws(ConfigurationFault) -> any ConfigurationDescribing {
    let text: String
    do {
      text = try String(contentsOfFile: path, encoding: .utf8)
    } catch {
      throw ConfigurationFault(path: path, reason: "\(error)")
    }
    let document: [String: ConfigValue]
    do {
      document = try documents.read(text)
    } catch {
      throw ConfigurationFault(path: path, reason: "\(error)")
    }
    switch loader.load(document) {
    case let .loaded(configuration):
      return configuration
    case let .refused(refusals):
      throw ConfigurationFault(
        path: path, reason: refusals.map(\.message).joined(separator: " "),
      )
    }
  }
}
