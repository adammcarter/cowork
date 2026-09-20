import Foundation
import Testing

/// A case that dispatches a REAL configured backend — the actual program, the
/// user's own credentials, tokens genuinely spent.
///
/// Off unless asked for, like `.soak`, and for a stronger reason: these cost
/// money, need the machine to be authenticated, and are only as reliable as
/// the vendor was that minute. A gate that needed them would be a gate nobody
/// could run offline.
///
/// They exist because everything else in this suite drives a fake or /bin/sh,
/// and a fake cannot tell you that a real worker's bytes reach disk while it
/// is still working. That gap is how a dispatch came to write nothing at all
/// until it ended, with every test green.
///
///     COWORK_LIVE=1 swift test --filter Live
public extension Trait where Self == ConditionTrait {
  static var live: ConditionTrait {
    .enabled(
      if: ProcessInfo.processInfo.environment["COWORK_LIVE"] == "1",
      "live: set COWORK_LIVE=1 to dispatch real backends, which spends real tokens",
    )
  }
}
