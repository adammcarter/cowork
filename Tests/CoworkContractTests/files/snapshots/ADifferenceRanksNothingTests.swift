import CoworkContract
import Testing

@Suite("files.snapshots.a-difference-ranks-nothing")
struct ADifferenceRanksNothingTests {
  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.a-difference-states-its-field-and-both-ends
  @Test func `a difference states its field and both ends`() throws {
    let moved = BackendSnapshot(fields: [BackendField(name: "model", value: "opus")])
      .differences(to: BackendSnapshot(fields: [BackendField(name: "model", value: "sonnet")]))

    let difference = try #require(moved.first)
    #expect(difference.field == "model")
    #expect(difference.before == "opus")
    #expect(difference.after == "sonnet")
    #expect(difference.description == "model: opus → sonnet")
  }

  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.a-difference-states-its-field-and-both-ends

  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.an-absent-end-says-so-rather-than-reading-as-empty
  @Test func `an absent end says so rather than reading as empty`() {
    let appeared = BackendSnapshot(fields: [])
      .differences(to: BackendSnapshot(fields: [BackendField(name: "effort", value: "high")]))

    // "" would be a value somebody configured; "absent" is the absence of one,
    // and the caller's user needs to be able to tell those apart.
    #expect(appeared.first?.before == "absent")
    #expect(appeared.first?.after == "high")
  }

  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.an-absent-end-says-so-rather-than-reading-as-empty

  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.a-committed-field-names-itself-and-prints-neither-end
  @Test func `a committed field names itself and prints neither end`() {
    let before = BackendSnapshot(fields: [
      BackendField(name: "env.API_KEY", value: "committed:aaa", committed: true),
    ])
    let after = BackendSnapshot(fields: [
      BackendField(name: "env.API_KEY", value: "committed:bbb", committed: true),
    ])

    let difference = before.differences(to: after).first

    // The field is named, because the reader has to know WHICH thing moved.
    // Neither commitment is printed: a commitment in a diagnostic would be a
    // disclosure channel for the value it exists to keep out of one.
    #expect(difference?.field == "env.API_KEY")
    #expect(difference?.before == BackendDifference.wasCommitted)
    #expect(difference?.after == BackendDifference.nowCommitted)
    #expect(difference?.before == "committed")
    #expect(difference?.after == "moved")
    #expect(difference?.description.contains("aaa") == false)
    #expect(difference?.description.contains("bbb") == false)
  }

  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.a-committed-field-names-itself-and-prints-neither-end

  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.nothing-is-ranked-excused-or-marked-cosmetic
  @Test func `nothing is ranked, excused or marked cosmetic`() {
    let before = Self.snapshot(["executable": "/bin/claude", "model": "opus", "effort": "high"])
    let after = Self.snapshot(["executable": "/usr/bin/claude", "model": "opus2", "effort": "low"])

    let moved = before.differences(to: after)

    // Three changes, three differences, all stated flatly. Which of them is
    // acceptable is the person's decision; a difference that sorted them by
    // severity would be cowork making it for them.
    #expect(moved.count == 3)
    #expect(Set(moved.map(\.field)) == ["executable", "model", "effort"])
    for difference in moved {
      #expect(!difference.before.isEmpty)
      #expect(!difference.after.isEmpty)
    }
  }

  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.nothing-is-ranked-excused-or-marked-cosmetic

  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.a-list-is-encoded-so-two-different-lists-cannot-read-alike
  @Test func `a list is encoded so two different lists cannot read alike`() {
    // `["a", "bc"]` against `["ab", "c"]`: the same letters, a different
    // configuration, and a refusal has to be able to show which one it saw.
    #expect(BackendSnapshot.list(["a", "bc"]) != BackendSnapshot.list(["ab", "c"]))
    #expect(BackendSnapshot.list([]) == "[]")
  }

  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.a-list-is-encoded-so-two-different-lists-cannot-read-alike

  // @use-case:files.snapshots.a-difference-ranks-nothing#unit-tests.a-list-escapes-what-would-otherwise-forge-its-own-shape
  @Test(arguments: [#"quo"te"#, #"back\slash"#, "new\nline"])
  func `a list escapes what would otherwise forge its own shape`(value: String) {
    let encoded = BackendSnapshot.list([value])

    #expect(encoded != BackendSnapshot.list([value, "second"]))
    #expect(encoded.hasPrefix("["))
    #expect(encoded.hasSuffix("]"))
  }
  // @use-case:end files.snapshots.a-difference-ranks-nothing#unit-tests.a-list-escapes-what-would-otherwise-forge-its-own-shape
}

private extension ADifferenceRanksNothingTests {
  static func snapshot(_ fields: [String: String]) -> BackendSnapshot {
    BackendSnapshot(fields: fields.keys.sorted().map {
      BackendField(name: $0, value: fields[$0] ?? "")
    })
  }
}
