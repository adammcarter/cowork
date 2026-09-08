/// Publishes an already-written inode through a held directory descriptor.
public protocol FilePublishing: Sendable {
  func publish(_ temporary: String, in directory: Int32, as name: String, exclusively: Bool) throws
}
