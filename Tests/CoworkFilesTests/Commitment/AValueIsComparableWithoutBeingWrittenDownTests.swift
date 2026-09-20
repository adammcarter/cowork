//: @use-case:files.commitment.a_value_is_comparable_without_being_written_down
import CoworkFiles
import Foundation
import Testing

@Suite("files.commitment.a_value_is_comparable_without_being_written_down")
struct AValueIsComparableWithoutBeingWrittenDownTests {
  @Test func `one value under one key commits the same way every time`() {
    let committing = KeyedCommitment(key: Self.key)

    #expect(
      committing.commitment(to: "sk-secret", named: "API_KEY")
        == committing.commitment(to: "sk-secret", named: "API_KEY"),
    )
  }

  @Test(arguments: ["sk-other", "sk-secre", "sk-secret ", "SK-SECRET", ""])
  func `a different value commits differently`(other: String) {
    let committing = KeyedCommitment(key: Self.key)

    #expect(
      committing.commitment(to: "sk-secret", named: "API_KEY")
        != committing.commitment(to: other, named: "API_KEY"),
    )
  }

  @Test func `one value under two keys does not compare`() {
    let mine = KeyedCommitment(key: Self.key)
    let theirs = KeyedCommitment(key: KeyedCommitment.freshKey())

    // The whole point of the key: a commitment decides equality for whoever
    // holds it and means nothing to anybody else.
    #expect(
      mine.commitment(to: "sk-secret", named: "API_KEY")
        != theirs.commitment(to: "sk-secret", named: "API_KEY"),
    )
  }

  @Test func `an absent value commits to its own absence`() {
    let committing = KeyedCommitment(key: Self.key)

    #expect(committing.commitment(to: nil, named: "API_KEY") == "absent")
    #expect(committing.commitment(to: nil, named: "OTHER") == "absent")
  }

  @Test func `absence is not the empty string`() {
    let committing = KeyedCommitment(key: Self.key)

    // A name nothing answers and a name answering with nothing are different
    // configurations, and a commitment that conflated them would miss the move
    // from one to the other entirely.
    #expect(
      committing.commitment(to: nil, named: "API_KEY")
        != committing.commitment(to: "", named: "API_KEY"),
    )
  }

  @Test func `the name is committed to as well as the value`() {
    let committing = KeyedCommitment(key: Self.key)

    // Moving a value from one entry to another is a change, not a pair of
    // coincidences that cancel out.
    #expect(
      committing.commitment(to: "sk-secret", named: "API_KEY")
        != committing.commitment(to: "sk-secret", named: "OTHER_KEY"),
    )
  }

  @Test func `the process-wide key commits consistently within this process`() {
    // Minted once per process, so two fingerprints taken here agree with each
    // other. A per-call key would make every comparison read as a rotation.
    #expect(
      KeyedCommitment.processWide.commitment(to: "sk-secret", named: "API_KEY")
        == KeyedCommitment.processWide.commitment(to: "sk-secret", named: "API_KEY"),
    )
  }
}

private extension AValueIsComparableWithoutBeingWrittenDownTests {
  /// One fixed key, so every case above compares against a known dial rather
  /// than against whatever the last test happened to mint.
  static let key = Data(repeating: 7, count: 32)
}

//: @use-case:end files.commitment.a_value_is_comparable_without_being_written_down
