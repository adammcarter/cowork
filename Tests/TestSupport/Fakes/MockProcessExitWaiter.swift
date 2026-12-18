import CoworkTransport

/// One parked wait for a made-up process to go.
struct MockProcessExitWaiter {
  let ticket: UInt64
  let pid: Int32
  let continuation: CheckedContinuation<Ready, Never>
}
