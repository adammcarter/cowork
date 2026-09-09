import CoworkRecords

struct OutputCursor: Sendable {
  let id: DispatchID
  let stream: WorkerStream
  let view: String
  let offset: Int
}
