import Foundation

/// WHAT TIME IT IS, for judging how old something is.
///
/// Swift's own `Clock` answers how long to wait and nothing about the calendar:
/// its instants are monotonic and mean nothing outside the process. The daemon
/// also has to compare a transcript's date with today's, and that is this — one
/// question, so a test's dial can answer it and Swift's clock alike.
public protocol WallClock: Sendable {
  /// The wall time now.
  var date: Date { get async }
}
