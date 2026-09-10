import CoworkRecords

package enum Settlements {
  package static func recording(
    _ id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    sealSecrets: Set<String> = [],
  ) -> any Settling {
    let cleanup = workspaceCleanup(
      records: records,
      workspaces: RecordedWorkspaces(),
      spawner: ProcessSpawner(),
    )
    return Settler(
      id: id,
      records: records,
      output: output,
      files: LaunchFileWriter(records: records),
      workspaceCleanup: cleanup,
      sealSecrets: sealSecrets,
    )
  }
}
