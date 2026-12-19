import CoworkContract

package struct OutputCursor: Sendable {
  package init(id: DispatchID, stream: OutputSource, view: String, offset: Int) {
    self.id = id
    self.stream = stream
    self.view = view
    self.offset = offset
  }

  package let id: DispatchID
  package let stream: OutputSource
  package let view: String
  package let offset: Int
}
