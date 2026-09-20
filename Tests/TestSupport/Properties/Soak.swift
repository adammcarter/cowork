import Foundation
import Testing

/// Load and soak cases live in the same suite as the row they prove, so a row
/// is one suite; they run only when asked for, so the gate stays fast.
///
///     COWORK_STRESS=1 scripts/tests/gate.sh
public extension Trait where Self == ConditionTrait {
  static var soak: ConditionTrait {
    .enabled(
      if: ProcessInfo.processInfo.environment["COWORK_STRESS"] == "1",
      "soak: set COWORK_STRESS=1 to run",
    )
  }
}
