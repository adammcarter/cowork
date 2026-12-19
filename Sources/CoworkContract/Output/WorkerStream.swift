/// The two things a worker writes.
public enum WorkerStream: String, Equatable, Sendable, Codable, CaseIterable {
  case stdout
  case stderr
}
