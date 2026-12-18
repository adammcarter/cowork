import Synchronization

/// A process's working directory that is not this process's.
///
/// The real one belongs to the whole test runner, so a test that moved it
/// would move every other suite's relative paths with it. This one starts
/// where it is told, moves when asked, and can refuse a move, as `chdir` does
/// for a directory that is not there.
public final class MockWorkingDirectory: Sendable {
  private let path: Mutex<String>
  private let refusesToMove: Bool

  public init(
    at path: String,
    refusesToMove: Bool = false,
  ) {
    self.path = Mutex(path)
    self.refusesToMove = refusesToMove
  }

  /// Where it is now.
  public var current: String {
    path.withLock { $0 }
  }

  /// Moves to `destination`, unless it refuses moves.
  public func change(to destination: String) {
    guard !refusesToMove else { return }
    path.withLock { $0 = destination }
  }
}
