import CoworkContract

/// The final accounting for one channel, with its facts kept apart: what is
/// being served, how the channel ended, and what retention took are three
/// independent observations, and no one of them is a summary of the others.
public struct OutputAccounting: Equatable, Sendable {
  public let availability: OutputAvailability
  /// Absent on a record whose capture predates channel endings.
  public let ending: StreamEnding?
  public let droppedBytes: Int
  /// The reason a sweep gave, present exactly when the answer is `purged`.
  public let purgeReason: String?

  /// Read from a capture and one fact only the record can supply: whether the
  /// dispatch is terminal, which is what makes an unsealed channel a loss
  /// rather than a channel still being written.
  public init(_ capture: CapturedOutput, terminal: Bool) {
    ending = capture.ending
    droppedBytes = capture.droppedBytes
    purgeReason = capture.purged ? Self.generationDeleted : nil
    availability = Self.resolve(capture, terminal: terminal)
  }

  public static let generationDeleted = "generation_deleted"

  /// Only a clean end-of-file over bytes nothing took is a complete suffix.
  public var isCompleteSuffix: Bool {
    ending?.isCompleteSuffix == true && availability == .available
  }

  private static func resolve(
    _ capture: CapturedOutput,
    terminal: Bool,
  ) -> OutputAvailability {
    if capture.purged {
      return .purged
    }
    if !capture.captured {
      return .neverCaptured
    }
    if terminal, !capture.sealed {
      return .lostToCrash
    }
    if capture.droppedBytes > 0 {
      return .truncated
    }
    if capture.bytes.isEmpty, capture.sealed {
      return .empty
    }
    return .available
  }
}
