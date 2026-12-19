import CoworkContract
import Foundation

/// Detect the old direct-directory format before a next writer creates any inode.
public struct LegacyRecordRoot: Sendable {
  public let root: URL
  public init(root: URL) {
    self.root = root
  }

  public func requireNative(for id: DispatchID? = nil) throws(RecordStoreFailure) {
    if id?.isLegacy == true {
      throw refusal(id)
    }
    let names: [String]
    do { names = try FileManager.default.contentsOfDirectory(atPath: root.path) } catch CocoaError
      .fileReadNoSuchFile { return } catch
    { throw .unreadable(
      nil,
      "cannot inspect records root: \(error)",
    ) }
    for name in names where DispatchID(name)?.isLegacy == true {
      let file = root.appending(path: name).appending(path: "record.json")
      // Refuse even damaged JSON or a symlink: damage never grants write permission.
      if (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil {
        throw refusal(DispatchID(name))
      }
    }
  }

  private func refusal(_ id: DispatchID?) -> RecordStoreFailure {
    .unwritable(
      id,
      "legacy root \(root.path): read-only history; use a separate records root "
        + "with --records or COWORK_RECORDS. The legacy daemon owns legacy workers; "
        + "this cowork never adopts or signals them.",
    )
  }
}
