import CoworkRecords

package enum Settlements {
  package static func recording(
    _ id: DispatchID, records: any RecordStoring, output: any OutputStoring,
  ) -> any Settling {
    Settler(id: id, records: records, output: output, files: LaunchFileWriter(records: records))
  }
}
