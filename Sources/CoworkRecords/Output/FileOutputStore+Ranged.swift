import CoworkContract
import Foundation

public extension FileOutputStore {
  // @use-case:records.output.a-stream-reads-back-in-bounded-chunks#code
  func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async throws(OutputStoreFailure) -> Data {
    let target = file(stream, id)
    guard offset >= 0, maximumBytes > 0,
          FileManager.default.fileExists(atPath: target.path) else { return Data() }
    do {
      return try OutputFile(url: target).read(from: offset, maximumBytes: maximumBytes)
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  // @use-case:end records.output.a-stream-reads-back-in-bounded-chunks#code
}
