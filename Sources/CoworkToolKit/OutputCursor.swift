import CoworkRecords

package struct OutputCursor: Sendable {
  package init(id: DispatchID, stream: WorkerStream, view: String, offset: Int) {
    self.id = id
    self.stream = stream
    self.view = view
    self.offset = offset
  }

  package let id: DispatchID
  package let stream: WorkerStream
  package let view: String
  package let offset: Int
}
