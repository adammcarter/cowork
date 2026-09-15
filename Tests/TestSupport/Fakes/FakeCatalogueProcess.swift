import CoworkWorkers
import Foundation

public actor FakeCatalogueProcess: ProcessHandle, ProcessInputWriting {
  public nonisolated let pid: Int32 = 123
  public nonisolated let events: AsyncStream<ProcessEvent>
  private let continuation: AsyncStream<ProcessEvent>.Continuation
  public private(set) var inputs: [Data] = []
  public private(set) var stopped = false

  public init() {
    let pair = AsyncStream<ProcessEvent>.makeStream()
    events = pair.stream
    continuation = pair.continuation
    continuation.yield(.output(.stdout, Data("{\"id\":".utf8)))
    continuation.yield(.output(.stdout, Data("0,\"result\":{}}\n".utf8)))
  }

  public func writeInput(_ bytes: Data) {
    inputs.append(bytes)
    continuation.yield(.output(.stdout, Data("{\"method\":\"notice\"}\n{\"id\":1,".utf8)))
    continuation.yield(.output(
      .stdout,
      Data("\"result\":{\"data\":[{\"id\":\"fragmented\"}]}}\n".utf8),
    ))
  }

  public func closeInput() {
    continuation.finish()
  }

  public func stop(gracePeriod: Duration) {
    stopped = true
    continuation.finish()
  }
}
