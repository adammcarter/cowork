import CoworkContract
import CoworkRecords
import Foundation

/// Accepts one pipe chunk, suspending its reader when the consumer falls behind.
package protocol ProcessOutputSending: Sendable {
  /// False ends further reads; the submitted bytes have still been accepted
  /// during bounded shutdown unless the consumer itself abandoned the stream.
  func send(_ bytes: Data, from stream: WorkerStream) async -> Bool
}
