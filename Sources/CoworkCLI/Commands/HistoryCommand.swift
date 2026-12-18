import ArgumentParser
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation

/// Offline inventory: no connector, adoption, lock, or records-root mutation.
public struct HistoryCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "history",
    abstract: "List native and read-only legacy history as JSONL; never supervise legacy workers.",
  )
  @Option(name: .customLong("records"), parsing: .unconditionalSingleValue)
  private var recordRoots: [String] = []
  /// `--records` when said; otherwise the daemon's own default root on `host`.
  public func records(on host: any BinaryHosting) -> String {
    recordRoots.first ?? BinaryPaths.defaultRecords(on: host)
  }

  public init() {}

  public mutating func validate() throws {
    guard recordRoots.count <= 1, recordRoots.first?.isEmpty != true
    else { throw ValidationError("Name a nonempty --records root.") }
  }

  public func run(on host: any BinaryHosting) async throws {
    let records = records(on: host)
    guard !records.isEmpty else { throw ValidationError("Name a nonempty --records root.") }
    let inventory = try await FileRecordStore(root: URL(filePath: records)).inventory()
    for line in try lines(of: inventory) {
      print(line)
    }
    if !inventory.refusals.isEmpty {
      throw ExitCode(74)
    }
  }

  /// What history prints for the records it reads on `host`: one JSON line
  /// for each record read, then one for each record refused.
  public func lines(on host: any BinaryHosting) async throws -> [String] {
    try await lines(of: FileRecordStore(root: URL(filePath: records(on: host))).inventory())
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
