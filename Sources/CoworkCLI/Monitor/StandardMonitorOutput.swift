import Foundation

struct StandardMonitorOutput: MonitorWriting {
  func line(_ value: String) throws {
    try FileHandle.standardOutput.write(contentsOf: Data((value + "\n").utf8))
  }
}
