import CoworkContract
import CoworkRecords

package enum Settlements {
  package static func recording(
    _ id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    sealSecrets: Set<String> = [],
    keptStream: (any KeptStreamJudging)? = nil,
    spawner: any ProcessSpawning = ProcessSpawner(),
  ) -> any Settling {
    let cleanup = workspaceCleanup(
      records: records,
      workspaces: RecordedWorkspaces(),
      spawner: spawner,
    )
    return Settler(
      id: id,
      records: records,
      output: output,
      files: LaunchFileWriter(records: records),
      workspaceCleanup: cleanup,
      sealSecrets: sealSecrets,
      keptStream: keptStream,
    )
  }
}
