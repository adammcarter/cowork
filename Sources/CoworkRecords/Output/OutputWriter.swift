/// Missing on older ledgers, whose output passed through cowork's append path.
enum OutputWriter: String, Codable {
  case kernel
}
