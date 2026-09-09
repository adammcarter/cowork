/// Materialized launch inputs. Carrier evidence is produced only after the file write succeeds.
struct LaunchPlan: Sendable {
  var spec: ProcessSpec
  let resolvedSecrets: Set<String>
  let carrierNotes: [String]
  let extraArguments: [String]
}
