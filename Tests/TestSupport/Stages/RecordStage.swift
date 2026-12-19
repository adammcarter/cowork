import CoworkContract
import Foundation

/// A dispatch id and a record nobody has touched, minted the same way for the
/// same seed. Nothing here holds a store, a process or a clock: a test that
/// only needs a real id or a real record starts here.
public enum RecordStage {
  public static func mint(seed: UInt64 = 1) -> DispatchID {
    var random = SeededGenerator(seed: seed)
    return DispatchID(minting: &random, at: seed)
  }

  public static func record(_ id: DispatchID) -> Record {
    Record(
      id: id,
      backend: "c",
      intent: "Prove waiting",
      origin: Origin(session: "s_1"),
      startedAt: Date(timeIntervalSince1970: 1_700_000_000),
    )
  }
}
