//: @use-case:credential.source.which_source_answered_enters_no_identity
import Foundation
import Testing

/// The journey for `credential.source.which_source_answered_enters_no_identity`.
///
/// ADR 032 clause 20, which changes nothing about identity and therefore has to
/// be checked rather than assumed. ADR 006 clause 10 stands: a continuation
/// fingerprint, configuration digest or capability row carries the credential
/// REFERENCE, and where a build commits to a resolved value it commits to a
/// keyed digest of it. **Which source answered does not enter any of them.**
///
/// ```
///   THE SAME BYTES, TWO SOURCES
///     run A   the value exported in the launch environment
///     run B   the identical value in `.env`, nothing exported
///   AND EVERY IDENTITY COWORK PUBLISHES MUST BE BYTE-IDENTICAL
/// ```
///
/// A build that folded the source, the file's path, or a flag for "resolved from
/// disk" into a digest would produce two different identities for one credential
/// — and every downstream comparison built on those identities would report a
/// change that did not happen, on the first machine where somebody moved a key
/// from their shell profile into the file.
///
/// `capabilities` is the surface, and it is the right one: it is the only tool
/// that publishes per-backend identity without running anything, and ADR 007
/// clause 8 already forbids it from resolving a credential at all. So the row
/// must be identical, and it must be identical for two reasons at once.
@Suite
struct WhichSourceAnsweredEntersNoIdentityJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Every `capabilities` row this station publishes.
    private func published(in environment: [String: String]) throws -> String {
        try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "capabilities", [:]) },
        ], environment: environment)[2]?.text ?? ""
    }

    @Test func `the same bytes from either source publish the same identity`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)

        // A: the environment answers, and there is no file at all.
        var exported = environment
        exported[CredentialPayload.reference] = CredentialPayload.fromFile
        stage.removeCredentialFile()
        let fromEnvironment = try published(in: exported)

        // B: the file answers, with the IDENTICAL bytes, and nothing exported.
        try stage.plantCredential(CredentialPayload.fromFile)
        let fromFile = try published(in: environment)

        #expect(!fromEnvironment.isEmpty, """
        `capabilities` published nothing at all, so this journey has nothing to compare.
        """)
        #expect(fromFile == fromEnvironment, """
        THE SAME CREDENTIAL PUBLISHED TWO IDENTITIES. One resolved from the launch environment \
        and one from `.env`, with the same bytes — and every comparison downstream of an \
        identity would then report a change on the first machine where somebody moved a key out \
        of their shell profile and into the file.

        environment: \(fromEnvironment.prefix(500))

        file:        \(fromFile.prefix(500))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `no identity names the source, the file or the value`() throws {
        // The positive claim underneath the equality: two rows can match and
        // both be wrong. What a row carries is the REFERENCE.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        try stage.plantCredential()

        let rows = try published(in: environment)

        #expect(rows.contains(CredentialPayload.reference), """
        no row names the credential reference, so a caller cannot see which credential a backend \
        needs: \(rows.prefix(500))
        """)
        #expect(!rows.contains(CredentialPayload.fromFile), """
        a resolved credential value reached a capability row. `capabilities` LOOKS and does not \
        RUN, and a row is one of the sinks a secret may not enter: \(rows.prefix(500))
        """)
        #expect(!rows.contains(stage.credentialFile.path), """
        a capability row names the credential file. The file is read and never copied into a \
        record, transcript or capability row: \(rows.prefix(500))
        """)
        #expect(!coworkStates("credential-source", in: rows), """
        a capability row states which source would answer. Clause 20 keeps that out of every \
        identity cowork publishes: \(rows.prefix(500))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.which_source_answered_enters_no_identity
