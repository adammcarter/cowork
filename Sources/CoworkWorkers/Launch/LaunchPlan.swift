/// Materialized launch inputs. Carrier evidence is produced only after the file write succeeds.
struct LaunchPlan: Sendable {
  let journal: (any TurnJournalReading)?
  var spec: ProcessSpec
  let resolvedSecrets: Set<String>
  let carrierNotes: [String]
  let extraArguments: [String]
  /// The request every turn is rebuilt from, carrier directory included, so a
  /// session's second process is handed the same carrier as its first.
  let invocation: InvocationRequest
}
