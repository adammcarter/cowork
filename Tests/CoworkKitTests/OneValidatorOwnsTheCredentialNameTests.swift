@testable import CoworkKit
import Foundation
import Testing

/// One validator, owned by `CredentialReference`, used by BOTH readers.
///
/// ADR 032 clause 16: a credential name is bounded at 256 ASCII characters
/// inclusive and shaped `[A-Za-z_][A-Za-z0-9_]*`, and the limit belongs to the
/// reference type rather than to the file parser. A parser-only limit lets
/// configuration accept an `env:NAME` the file could never legally define — an
/// unreachable reference by construction, and one nobody would find until a
/// dispatch failed with a credential that is "absent" from a file it could not
/// have been written into.
///
/// ```
///   THE SHAPE     [A-Za-z_][A-Za-z0-9_]*
///   THE BOUND     256 ASCII characters INCLUSIVE
///   THE OWNER     CredentialReference — the configuration reader and the
///                 credential-file parser both ask it, so neither can accept
///                 what the other refuses
/// ```
///
/// The refusals are checked at the reference AND through the configuration
/// reader, because "the validator is strict" and "configuration uses the
/// validator" are two claims and only the second one protects anybody.
@Suite
struct OneValidatorOwnsTheCredentialNameTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    /// 256 A's, and 257 of them. Written as a computation so the numbers in the
    /// test are the numbers in the ADR rather than a run of characters somebody
    /// counted once.
    private static func name(ofLength length: Int) -> String {
        String(repeating: "A", count: length)
    }

    @Test(arguments: [
        // A digit first. The shape exists so a name is a name in every shell,
        // every dotenv reader and every `export` line ever written.
        "1BAD",
        // Punctuation a shell would refuse to export.
        "A-B", "A.B", "A$B", "A/B", "A:B", "A=B",
        // Layout inside a name. `.env` trims layout AROUND a name at step 9 and
        // never inside one, so this is a name and not a formatting question.
        "A B", "A\tB",
        // Layout outside it, which the configuration reader never trims at all.
        " NAME", "NAME ",
        // Not ASCII. The bound is stated in ASCII characters, and a name whose
        // bytes and characters disagree is a bound two readers would measure
        // differently.
        "naïve", "KEY\u{FEFF}",
    ])
    func `refuses a name the credential file could never define`(name: String) {
        #expect(CredentialReference(configValue: "env:\(name)") == nil, """
        `env:\(name)` was accepted as a reference. A file parser that later refuses this name \
        leaves configuration holding a pointer to a credential nobody can ever legally supply.
        """)
    }

    @Test(arguments: ["A", "Z", "_", "a", "NAME", "A_1", "_9", "lower_case_9",
                      "ANTHROPIC_API_KEY", "COWORK_RED_SOURCE_TOKEN"])
    func `accepts a name both readers can carry`(name: String) {
        // The other half, without which every refusal above is satisfied by a
        // validator that refuses everything.
        #expect(CredentialReference(configValue: "env:\(name)")
            == CredentialReference(form: .environment, name: name))
    }

    @Test func `accepts a name of exactly the bound`() {
        #expect(CredentialReference(configValue: "env:\(Self.name(ofLength: 256))")?.name
            == Self.name(ofLength: 256), "256 characters is INCLUSIVE")
    }

    @Test func `refuses a name one character past the bound`() {
        #expect(CredentialReference(configValue: "env:\(Self.name(ofLength: 257))") == nil)
    }

    @Test(arguments: ["1BAD", "A-B", "A B"])
    func `configuration refuses a reference the file could never define`(name: String) {
        // The claim that matters. A strict validator nobody calls protects
        // nothing, and this is the one call site that exists today.
        #expect(throws: Configuration.Invalid.credentialNotAReference(table: "provider.x")) {
            try read("""
            [provider.x]
            base_url = "https://api.example.com"
            kind = "openai_compatible"
            credential = "env:\(name)"
            """)
        }
    }

    @Test func `configuration still accepts an ordinary reference`() throws {
        let file = try read("""
        [provider.x]
        base_url = "https://api.example.com"
        kind = "openai_compatible"
        credential = "env:ANTHROPIC_API_KEY"
        """)

        #expect(file.providers["x"]?.credential
            == CredentialReference(form: .environment, name: "ANTHROPIC_API_KEY"))
    }

    @Test func `the credential ceiling is the standing ceiling, not a second number`() {
        // Clause 16: "`Standing.ceilingBytes` already, so it is one number to
        // remember rather than two." The journeys cannot say this — `CoworkTests`
        // depends on `Cowork` and not on `CoworkKit`, deliberately, because its
        // subject is the wire — so here is the only place the two can be
        // compared at all.
        //
        // It pins that the number the credential file is specified against is
        // the number this repository already has. It does NOT pin that the
        // reader reads the constant rather than a literal of its own; nothing
        // outside that reader can, and the journeys' 65,536-then-65,537
        // boundary is what catches a reader that chose a different one.
        #expect(StandingProse.ceilingBytes == 65_536, """
        the standing ceiling moved. The credential file's bound is specified as the SAME number, \
        so a change here quietly turns one number into two.
        """)
    }
}
