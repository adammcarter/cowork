import CoworkContract
import CoworkRecords
import Foundation

/// Bounded independently per stream; credentials spanning events remain undecidable until redacted.
actor TeardownCapture {
  private var stdout: any Redacting
  private var stderr: any Redacting
  private var out = Data()
  private var err = Data()
  init(secrets: Set<String>) {
    stdout = credentialRedactor(secrets: secrets)
    stderr = credentialRedactor(secrets: secrets)
  }

  func consume(_ bytes: Data, stream: WorkerStream) {
    if stream == .stdout {
      out.append(stdout.consume(bytes).prefix(max(0, 65536 - out.count)))
    } else {
      err.append(stderr.consume(bytes).prefix(max(0, 65536 - err.count)))
    }
  }

  func save(_ id: DispatchID, records: any TeardownRecording) async throws {
    out.append(stdout.finish().prefix(max(0, 65536 - out.count)))
    err.append(stderr.finish().prefix(max(0, 65536 - err.count)))
    try await records.recordTeardown(id, stdout: out, stderr: err)
  }
}
