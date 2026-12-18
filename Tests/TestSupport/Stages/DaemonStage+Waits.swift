import CoworkRecords

/// What a daemon test waits for on its stage, each answered by a fake that
/// moves when it changes rather than by polling the wall clock.
///
/// Every wait answers false only when the waiting test was cancelled first, as
/// by its time limit, so a test can `try #require` one before joining a daemon
/// whose departure would otherwise never come.
public extension DaemonStage {
  /// True once the scripted spawner has been asked for `count` processes. The
  /// daemon reserves a dispatch before it spawns one, so each is already held.
  func spawned(_ count: Int) async -> Bool {
    await spawner.until { $0.handles.count >= count }
  }

  /// True once dispatch `number`'s record carries an ending.
  func ended(_ number: Int) async -> Bool {
    let id = Self.id(number)
    return await records.records.until { $0.read(id)?.ending != nil }
  }

  /// True once dispatch `number`'s record carries its completion, which is
  /// written after its ending and its sealed output.
  func completed(_ number: Int) async -> Bool {
    let id = Self.id(number)
    return await records.records.until { $0.read(id)?.completion != nil }
  }
}
