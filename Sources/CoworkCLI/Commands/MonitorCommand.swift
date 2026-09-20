import ArgumentParser
import CoworkRecords
import Foundation

public struct MonitorCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "monitor",
    abstract: "Watch dispatch IDs, legacy tokens, or a session until durable completion.",
  )
  @Argument public var tokens: [String] = []
  @Option(name: .customLong("records"), parsing: .unconditionalSingleValue)
  private var recordsSpellings: [String] = []
  @Option(name: .customLong("session"), parsing: .unconditionalSingleValue)
  private var sessionSpellings: [String] = []
  @Option(name: .customLong("for"), parsing: .unconditionalSingleValue)
  private var boundSpellings: [String] = []
  @Option(name: .customLong("every"), parsing: .unconditionalSingleValue)
  private var everySpellings: [String] = []
  @Option(name: .customLong("include"), parsing: .unconditionalSingleValue)
  private var includeSpellings: [String] = []
  @Option(name: .customLong("emit"), parsing: .unconditionalSingleValue)
  private var emitSpellings: [String] = []
  /// `--records` when said; otherwise the same root the daemon serves by
  /// default (COWORK_RECORDS, then ~/.cowork/records), so a person at the
  /// keyboard does not have to know where cowork keeps its own records.
  public var records: String {
    recordsSpellings.first ?? BinaryPaths.defaultRecords()
  }

  public var session: String? {
    sessionSpellings.first
  }

  public var forSpelling: String? {
    boundSpellings.first
  }

  public var every: String {
    everySpellings.first ?? "60s"
  }

  public var include: String {
    includeSpellings.first ?? "state,output,mirror"
  }

  public var emit: String {
    emitSpellings.first ?? "text"
  }

  public var bound: Double? {
    forSpelling.flatMap(Self.seconds)
  }

  public init() {}
  public mutating func validate() throws {
    for (flag, values) in [
      ("--records", recordsSpellings), ("--session", sessionSpellings),
      ("--for", boundSpellings), ("--every", everySpellings),
      ("--include", includeSpellings), ("--emit", emitSpellings),
    ] where values.count > 1 {
      throw ValidationError("'\(flag)' was said twice. Say it once.")
    }
    if session?.hasPrefix("--") == true {
      throw ValidationError("--session needs a lineage root.")
    }

    guard !records.isEmpty, tokens.isEmpty != (session == nil), Set(tokens).count == tokens.count,
          tokens.allSatisfy({ !$0.isEmpty }), session?.isEmpty != true
    else {
      throw ValidationError("Name unique tokens or --session, and a nonempty --records root.")
    }
    if let forSpelling, Self.seconds(forSpelling).map({ $0 >= 0 }) != true {
      throw ValidationError("--for takes seconds with a unit, such as 60s.")
    }
    guard Self.seconds(every).map({ $0 > 0 }) == true else {
      throw ValidationError("--every takes positive seconds with a unit, such as 1s.")
    }
    let facts = Set(include.split(separator: ",", omittingEmptySubsequences: false)
      .map(String.init))
    guard include == "none" ||
      (!facts.isEmpty && facts.isSubset(of: ["state", "output", "mirror"]))
    else {
      throw ValidationError("--include takes state,output,mirror or none.")
    }
    guard ["text", "jsonl"].contains(emit)
    else { throw ValidationError("--emit takes text or jsonl.") }
  }

  public func run() async throws {
    let monitor = RecordMonitor(
      source: LocalMonitorSource(root: URL(filePath: records)),
      output: StandardMonitorOutput(),
    )
    let status = try await monitor.run(
      tokens: tokens,
      session: session,
      bound: bound,
      every: Self.seconds(every) ?? 60,
      rendering: MonitorRendering(include: include, json: emit == "jsonl"),
    )
    if status != 0 {
      throw ExitCode(status)
    }
  }

  private static func seconds(_ text: String) -> Double? {
    guard text.last == "s", let value = Double(text.dropLast()), value.isFinite else { return nil }
    return value
  }
}
