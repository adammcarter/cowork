@testable import CoworkKit
import Foundation
import Testing

/// Longest-first ordering, at the layer it lives.
///
/// `CredentialRedaction` sorts its patterns longest-first so that a value which
/// is a prefix or a suffix of another cannot win a match the longer one should
/// have had. `matchLength(at:)` returns the FIRST pattern that matches, so the
/// order of that array is the whole of the rule.
///
/// **Why this is a unit test and not a journey.** The shipped product resolves
/// at most ONE credential per dispatch — `Descriptor.resolvedCredential` and
/// `Provider.resolvedCredential` are both `String?`, and both construction
/// sites in `Dispatcher` wrap that single optional in a one-element array. A
/// one-element array is already sorted, so no configuration a person can write
/// reaches this comparison, and no journey through the real binary can either.
/// The redaction journey measured 2026-08-13 could not distinguish the two
/// orderings for exactly that reason: its fixture resolves one credential, and
/// the ordering was argued rather than asserted.
///
/// The rule is not therefore worthless — it is the guard standing in front of
/// the first build that redacts two values together, and a build that lost it
/// would leak the TAIL of the longer value while looking perfectly redacted.
/// So it is pinned here, one layer below the wire, where the behaviour is
/// reachable at all.
@Suite
struct ALongerCredentialWinsTheMatchItShouldHaveHadTests {

    /// A short credential that is a strict PREFIX of the long one. Both are
    /// past `shortestPattern`, so both are kept as patterns.
    private static let short = "sk-red-OVERLAP-PREFIX"
    private static let long = "sk-red-OVERLAP-PREFIX-AND-THEN-THE-TAIL-THAT-LEAKS"

    private func redacted(_ text: String, values: [String]) -> String {
        let redactor = try! #require(CredentialRedactor(CredentialRedaction(values: values)))
        var out = redactor.consume(Data(text.utf8))
        out.append(redactor.flush())
        return String(decoding: out, as: UTF8.self)
    }

    @Test func `keeps the patterns longest first however they were handed over`() {
        // The ordering is a property of the built value, and it must not depend
        // on the order the caller happened to pass them in.
        for values in [[Self.short, Self.long], [Self.long, Self.short]] {
            let redaction = CredentialRedaction(values: values)
            let lengths = redaction.patterns.map(\.count)
            #expect(lengths == lengths.sorted(by: >), """
            handed \(values.map(\.count)), the patterns came out \(lengths). A shorter pattern \
            ahead of a longer one is matched first, and every occurrence of the longer value \
            then keeps its tail.
            """)
        }
    }

    @Test(arguments: [[short, long], [long, short]])
    func `a value that is a prefix of another leaves no tail behind`(values: [String]) {
        // The consequence a caller can SEE. With the shorter pattern first, the
        // prefix matches inside the longer value, is replaced, and the rest of
        // the credential — `-AND-THEN-THE-TAIL-THAT-LEAKS` — is published as
        // ordinary text sitting immediately after a redaction marker, which
        // reads at a glance exactly like a transcript that was redacted.
        let text = "HEAD-\(Self.long)-TAIL"

        let out = redacted(text, values: values)

        #expect(!out.contains("AND-THEN-THE-TAIL-THAT-LEAKS"), """
        the remainder of the longer credential survived the redaction: \(out)
        """)
        #expect(!out.contains(Self.short), "the shorter credential survived too: \(out)")
        // Anti-vacuity: the surrounding bytes are still there, so the absences
        // above are a redaction rather than an empty answer.
        #expect(out.hasPrefix("HEAD-") && out.hasSuffix("-TAIL"), """
        the worker's own bytes are gone as well, so nothing above is about redaction: \(out)
        """)
    }

    @Test func `each value is still replaced when it stands on its own`() {
        // The other half, so the arm above cannot be satisfied by a build that
        // simply drops the shorter pattern. Both values are real credentials
        // and both must go when they appear alone.
        let out = redacted("A-\(Self.short)-B-\(Self.long)-C", values: [Self.short, Self.long])

        #expect(!out.contains(Self.short), "\(out)")
        #expect(!out.contains("AND-THEN-THE-TAIL-THAT-LEAKS"), "\(out)")
        #expect(out.hasPrefix("A-") && out.hasSuffix("-C"), "\(out)")
    }
}
