/// Materialized launch inputs. Carrier evidence is produced only after the file write succeeds.
struct LaunchPlan: Sendable {
  let journal: (any TurnJournalReading)?
  var spec: ProcessSpec
  let resolvedSecrets: Set<String>
  let carrierNotes: [String]
  let extraArguments: [String]
}
