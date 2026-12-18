import ArgumentParser
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation

/// Offline inventory: no connector, adoption, lock, or records-root mutation.
public struct HistoryCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "history",
    abstract: "List native and read-only legacy history as JSONL; never supervise legacy workers.",
  )
  @Option(name: .customLong("records"), parsing: .unconditionalSingleValue)
  private var recordRoots: [String] = []
  /// `--records` when said; otherwise the daemon's own default root.
  public var records: String {
    recordRoots.first ?? BinaryPaths.defaultRecords()
  }

  public init() {}

  public mutating func validate() throws {
    guard recordRoots.count <= 1,
          !records.isEmpty else { throw ValidationError("Name a nonempty --records root.") }
  }

  public func run() async throws {
    let inventory = try await FileRecordStore(root: URL(filePath: records)).inventory()
    for line in try lines(of: inventory) {
      print(line)
    }
    if !inventory.refusals.isEmpty {
      throw ExitCode(74)
    }
  }

  /// What history prints for the records under `records`: one JSON line
  /// for each record read, then one for each record refused.
  public func lines() async throws -> [String] {
    try await lines(of: FileRecordStore(root: URL(filePath: records)).inventory())
  }

  private func lines(of inventory: RecordInventory) throws -> [String] {
    var lines: [String] = []
    for record in inventory.records {
      let value: JSON = [
        "id": .string(record.id.value),
        "backend": .string(record.backend),
        "state": .string(record.state.rawValue),
        "completed": .bool(record.completion != nil),
        "evidence": .string(record.id.isLegacy
          ? "legacy history, unproven by next" : "native record"),
      ]
      try lines.append(String(decoding: value.bytes(), as: UTF8.self))
    }
    for refusal in inventory.refusals {
      // @use-case:binary.surface2.legacy-history#history-refusal
      try lines.append(String(
        decoding: CommandLineFailure.fields(of: refusal).bytes(),
        as: UTF8.self,
      ))
      // @use-case:end binary.surface2.legacy-history#history-refusal
    }
    return lines
  }
}
