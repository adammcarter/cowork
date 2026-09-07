import Foundation
import Synchronization

/// The files a launch writes before the process starts, and removes at
/// settlement. Owner-only, and never anywhere but where the launch says.
public protocol LaunchFileWriting: Sendable {
  func write(_ contents: String, to path: String, for id: DispatchID) throws
  /// Where a flag row\'s servers file goes: beside the record, never in a workspace.
  func toolServerConfigPath(for id: DispatchID) -> String
  /// Removes every file written for this launch.
  func removeAll(for id: DispatchID)
}

import CoworkRecords
