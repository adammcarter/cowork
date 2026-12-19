import CoworkFiles
import Foundation
import Testing

@Suite("files.commitment.a-commitment-discloses-nothing-about-its-value")
struct ACommitmentDisclosesNothingAboutItsValueTests {
  // @use-case:files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.the-commitment-carries-no-part-of-the-value
  // Every value here holds a character hex cannot spell, so "is it in there"
  // is a real question. A one-letter value like "a" is not: it appears in
  // almost any digest by chance, and the test would be checking arithmetic.
  @Test(arguments: ["hunter2", "correct horse", String(repeating: "x", count: 4096)])
  func `the commitment carries no part of the value`(value: String) {
    let committed = KeyedCommitment(key: Self.key).commitment(to: value, named: "API_KEY")

    #expect(!committed.contains(value))
    #expect(committed.hasPrefix("committed:"))
    // Fixed width whatever went in, so the length of the value cannot be read
    // off the length of its commitment: HMAC-SHA256 as sixty-four hex digits.
    #expect(committed.count == "committed:".count + 64)
  }

  // @use-case:end files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.the-commitment-carries-no-part-of-the-value

  // @use-case:files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.a-guessable-value-is-not-enumerable-without-the-key
  @Test func `a guessable value is not enumerable without the key`() {
    // The reason this is an HMAC and not a plain digest. An unkeyed hash of a
    // low-entropy value IS the value: anyone holding the record could try the
    // candidates until one matched. Standing in for that attacker here — the
    // whole space of a one-digit secret, hashed under a key we do not hold.
    let theirs = KeyedCommitment(key: KeyedCommitment.freshKey())
    let target = theirs.commitment(to: "7", named: "PIN")

    let mine = KeyedCommitment(key: Self.key)
    let everyCandidate = (0 ... 9).map { mine.commitment(to: "\($0)", named: "PIN") }

    #expect(
      !everyCandidate.contains(target),
      "the search space is exhausted and the key still holds",
    )
  }

  // @use-case:end files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.a-guessable-value-is-not-enumerable-without-the-key

  // @use-case:files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.no-two-name-and-value-pairs-collide-by-concatenation
  @Test func `no two name and value pairs collide by concatenation`() {
    let committing = KeyedCommitment(key: Self.key)

    // The encoding is length-delimited for exactly this: "AB" + "C" and
    // "A" + "BC" concatenate alike, and a commitment that ran them together
    // would call two different configurations the same one.
    #expect(
      committing.commitment(to: "C", named: "AB")
        != committing.commitment(to: "BC", named: "A"),
    )
  }

  // @use-case:end files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.no-two-name-and-value-pairs-collide-by-concatenation

  // @use-case:files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.a-value-carrying-the-encoding-s-own-punctuation-cannot-forge-a-boundary
  @Test(arguments: [("", "x"), ("x", ""), ("1:2", "3"), ("1", "2:3")])
  func `a value carrying the encoding's own punctuation cannot forge a boundary`(
    pair: (name: String, value: String),
  ) {
    let committing = KeyedCommitment(key: Self.key)
    let forged = committing.commitment(to: pair.value, named: pair.name)
    let plain = committing.commitment(to: pair.name, named: pair.value)

    #expect(forged != plain)
  }
  // @use-case:end files.commitment.a-commitment-discloses-nothing-about-its-value#unit-tests.a-value-carrying-the-encoding-s-own-punctuation-cannot-forge-a-boundary
}

private extension ACommitmentDisclosesNothingAboutItsValueTests {
  static let key = Data(repeating: 7, count: 32)
}
