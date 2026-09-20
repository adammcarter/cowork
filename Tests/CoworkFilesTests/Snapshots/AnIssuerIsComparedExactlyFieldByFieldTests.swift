//: @use-case:files.snapshots.an_issuer_is_compared_exactly_field_by_field
import CoworkFiles
import Testing

@Suite("files.snapshots.an_issuer_is_compared_exactly_field_by_field")
struct AnIssuerIsComparedExactlyFieldByFieldTests {
  @Test func `a snapshot differs nowhere from itself`() {
    let snapshot = Self.snapshot(["executable": "/bin/claude", "model": "opus"])

    #expect(snapshot.differences(to: snapshot).isEmpty)
  }

  @Test func `one moved field is exactly one named difference`() {
    let before = Self.snapshot(["executable": "/bin/claude", "model": "opus"])
    let after = Self.snapshot(["executable": "/bin/claude", "model": "sonnet"])

    let moved = before.differences(to: after)

    #expect(moved.count == 1)
    #expect(moved.first?.field == "model")
    #expect(moved.first?.before == "opus")
    #expect(moved.first?.after == "sonnet")
  }

  @Test func `a field present on one side only is a difference`() {
    let without = Self.snapshot(["executable": "/bin/claude"])
    let with = Self.snapshot(["executable": "/bin/claude", "effort": "high"])

    let appeared = without.differences(to: with)
    #expect(appeared.count == 1)
    #expect(appeared.first?.field == "effort")
    #expect(appeared.first?.before == "absent")
    #expect(appeared.first?.after == "high")

    let vanished = with.differences(to: without)
    #expect(vanished.count == 1)
    #expect(vanished.first?.field == "effort")
    #expect(vanished.first?.before == "high")
    #expect(vanished.first?.after == "absent")
  }

  @Test func `several changes at once are several differences`() {
    let before = Self.snapshot(["executable": "/bin/claude", "model": "opus", "effort": "high"])
    let after = Self.snapshot(["executable": "/bin/codex", "model": "gpt", "effort": "high"])

    let moved = before.differences(to: after)

    // Nothing is swallowed by anything else: a package upgrade that rewrote the
    // executable and a model swap are both stated, and cowork does not decide
    // that one explains the other.
    #expect(moved.count == 2)
    #expect(Set(moved.map(\.field)) == ["executable", "model"])
  }

  @Test func `the same fields in a different order still agree`() {
    let one = BackendSnapshot(fields: [
      BackendField(name: "executable", value: "/bin/claude"),
      BackendField(name: "model", value: "opus"),
    ])
    let other = BackendSnapshot(fields: [
      BackendField(name: "model", value: "opus"),
      BackendField(name: "executable", value: "/bin/claude"),
    ])

    #expect(one.differences(to: other).isEmpty)
  }

  @Test func `differences arrive in a fixed order`() {
    let before = Self.snapshot(["a": "1", "b": "2", "c": "3"])
    let after = Self.snapshot(["a": "9", "b": "8", "c": "7"])

    // One change reads the same way twice, so a refusal can be recognised
    // rather than re-derived every time it is seen.
    #expect(before.differences(to: after).map(\.field)
      == before.differences(to: after).map(\.field))
  }

  @Test func `two empty snapshots differ nowhere`() {
    let empty = BackendSnapshot(fields: [])

    #expect(empty.differences(to: empty).isEmpty)
    #expect(empty.differences(to: Self.snapshot(["a": "1"])).count == 1)
  }
}

private extension AnIssuerIsComparedExactlyFieldByFieldTests {
  /// Ordered by name, so a test writing a dictionary gets a stable snapshot.
  static func snapshot(_ fields: [String: String]) -> BackendSnapshot {
    BackendSnapshot(fields: fields.keys.sorted().map {
      BackendField(name: $0, value: fields[$0] ?? "")
    })
  }
}

//: @use-case:end files.snapshots.an_issuer_is_compared_exactly_field_by_field
