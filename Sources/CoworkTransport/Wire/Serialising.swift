/// WHERE A CONNECTION'S WRITES RUN: one at a time, in the order claimed.
///
/// This is not something actor isolation gives you. A write has to cope with a
/// short write — a socket buffer is finite and a 512 KiB reply does not fit in
/// one — and coping means suspending until there is room; an actor that
/// suspends is an actor another call may enter. Measured 2026-09-02 on the
/// build this replaces: a notification sent while a large reply was half
/// written went out INTO THE MIDDLE OF IT, and the client saw a parse error one
/// pipe buffer in. So a write holds its TURN across every suspension, and the
/// next begins only when it is whole.
///
/// ```
///   send(A) ──► takes its turn, writes A whole ──► returns
///   send(B) ──► waits for A ─────────► writes B whole ──► returns
/// ```
public protocol Serialising: Sendable {
  /// Run this after everything already claimed, holding the turn across every
  /// suspension inside it, and answer what it said.
  func inOrder(_ work: @escaping @Sendable () async -> WireFault?) async -> WireFault?
}
