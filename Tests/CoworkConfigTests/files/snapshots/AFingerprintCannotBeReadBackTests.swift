import CoworkConfig
import CoworkContract
import Testing

@Suite("files.snapshots.a-fingerprint-cannot-be-read-back")
struct AFingerprintCannotBeReadBackTests {
  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-fingerprint-carries-no-field-it-was-made-from
  @Test func `the fingerprint carries no field it was made from`() {
    let snapshot = BackendSnapshot(fields: [
      BackendField(name: "executable", value: "/bin/claude"),
      BackendField(name: "env.API_KEY", value: "committed:abc123", committed: true),
    ])

    let fingerprint = snapshot.digest

    #expect(fingerprint.hasPrefix("cw-fp-"))
    for field in snapshot.fields {
      #expect(!fingerprint.contains(field.name), "\(field.name) is readable")
      #expect(!fingerprint.contains(field.value), "\(field.name)'s value is readable")
    }
  }

  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-fingerprint-carries-no-field-it-was-made-from

  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-fingerprint-is-one-fixed-width-whatever-it-measured
  @Test(arguments: [0, 1, 2, 16])
  func `the fingerprint is one fixed width whatever it measured`(count: Int) {
    let snapshot = BackendSnapshot(fields: (0 ..< count).map {
      BackendField(name: "field\($0)", value: String(repeating: "x", count: $0 * 100))
    })

    // Otherwise the size of a configuration could be read off the size of the
    // string naming it.
    #expect(snapshot.digest.count == "cw-fp-".count + 64)
  }

  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-fingerprint-is-one-fixed-width-whatever-it-measured

  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.two-field-sets-that-concatenate-alike-fingerprint-differently
  @Test func `two field sets that concatenate alike fingerprint differently`() {
    // `name|value` run together, "a" + "bc" against "ab" + "c". The encoding is
    // typed and length-delimited so no value can masquerade as structure.
    let one = BackendSnapshot(fields: [BackendField(name: "a", value: "bc")])
    let other = BackendSnapshot(fields: [BackendField(name: "ab", value: "c")])

    #expect(one.digest != other.digest)
  }

  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.two-field-sets-that-concatenate-alike-fingerprint-differently

  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.a-value-holding-the-encoding-s-own-punctuation-cannot-forge-a-field
  @Test func `a value holding the encoding's own punctuation cannot forge a field`() {
    let honest = BackendSnapshot(fields: [
      BackendField(name: "a", value: "1"),
      BackendField(name: "b", value: "2"),
    ])
    let forged = BackendSnapshot(fields: [
      BackendField(name: "a", value: "1\nb|V1:2"),
    ])

    #expect(honest.digest != forged.digest)
  }

  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.a-value-holding-the-encoding-s-own-punctuation-cannot-forge-a-field

  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.field-count-is-part-of-the-fingerprint
  @Test func `field count is part of the fingerprint`() {
    let one = BackendSnapshot(fields: [BackendField(name: "a", value: "")])
    let two = BackendSnapshot(fields: [
      BackendField(name: "a", value: ""),
      BackendField(name: "b", value: ""),
    ])

    #expect(one.digest != two.digest)
  }

  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.field-count-is-part-of-the-fingerprint

  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-same-fields-fingerprint-the-same-way-every-time
  @Test func `the same fields fingerprint the same way every time`() {
    let fields = [
      BackendField(name: "executable", value: "/bin/claude"),
      BackendField(name: "model", value: "opus"),
    ]

    // No key and no salt here on purpose: unlike a commitment, a fingerprint
    // has to agree with one taken in another process and on another day, which
    // is the whole job of naming an issuer across a conversation.
    #expect(BackendSnapshot(fields: fields).digest == BackendSnapshot(fields: fields).digest)
  }
  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#unit-tests.the-same-fields-fingerprint-the-same-way-every-time
}
