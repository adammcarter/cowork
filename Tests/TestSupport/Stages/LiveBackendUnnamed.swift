import Foundation

/// A live run that named no backend: refused, so it never dispatches every
/// installed row at whatever model each defaults to.
public struct LiveBackendUnnamed: Error, CustomStringConvertible {
  public var description: String {
    "live: set \(LiveBackendStage.backendVariable)=<row>/<model> (e.g. codex/gpt-5.6-luna), and "
      + "\(LiveBackendStage.effortVariable) where the row takes an effort; "
      + "a live run dispatches only that backend"
  }
}
