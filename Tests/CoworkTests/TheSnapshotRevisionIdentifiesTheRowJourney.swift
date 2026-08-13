//: @use-case:catalogue.the_snapshot_revision_identifies_the_row_it_answered_about
import Foundation
import Testing

/// `configuration-snapshot-revision` is the word that says WHICH configuration a
/// server is holding, and it canonicalises a provider row as its name and base
/// URL alone. Two files that differ in what the row actually does therefore
/// claim to be one snapshot.
///
/// **Reproduced against shipped code, which is what makes this a regression test
/// rather than a new requirement:**
///
/// ```
///   credential = "env:KEY_ONE"  vs  "env:KEY_TWO"     same revision today
///   kind = default              vs  kind = anthropic  same revision today
///   chat_path = A               vs  chat_path = B     same revision today
///   models_path                                        not a key yet
/// ```
///
/// Every one of those changes the CONTRACT the row speaks — which secret is
/// sent, how the request is shaped, which resource is addressed — and a revision
/// that cannot tell them apart lets two servers holding different contracts say
/// the same word to a caller who is using it to decide whether their facts are
/// still current.
///
/// The fourth case is the one that pins WHERE identity is computed. `Provider`
/// normalises an omitted path into its dialect's default at construction, so a
/// row that says nothing and a row that spells out that exact default are the
/// same object by the time anything downstream sees them — and identity computed
/// from the object cannot distinguish a file that named the path from one that
/// inherited it. They are two different files and two different snapshots.
///
/// The credential's VALUE is the one thing that must NOT move it: a revision
/// that changed when an environment variable did would leak whether a secret is
/// set, and would make one file two snapshots depending on who launched cowork.
@Suite
struct TheSnapshotRevisionIdentifiesTheRowJourney {
    private let stage: JourneyStage
    private let host: String

    init() throws {
        stage = try JourneyStage()
        host = "http://127.0.0.1:\(try vacatedPort())"
    }

    /// A kernel-chosen local port released before this suite instance uses it.
    /// Rows with a models path may probe it and receive an immediate refusal;
    /// no fixed port and no external host becomes part of snapshot tests.

    /// The revision one configuration produces, from one whole cowork process.
    private func revision(of providerRows: String,
                          launchedWith extra: [String: String] = [:]) throws -> String? {
        var environment = try stage.catalogueConfigured(providerRows)
        for (name, value) in extra { environment[name] = value }
        return try capabilityAnswer(from: environment).snapshotRevision
    }

    /// The dialect a row names when the arm is not about the dialect.
    ///
    /// Written by the CALLER rather than defaulted here, because `kind` is
    /// required on a provider row (ADR 008 clause 8) and a helper that supplied
    /// one would put a fixture back in the position the product just left: a
    /// dialect nobody in the test wrote.
    private static let openAI = #"kind = "openai_compatible""#

    private func row(_ body: String) -> String {
        """
        [provider.served]
        base_url = "\(host)"
        \(body)

        """
    }

    /// The same question asked of a `[cli.*]` row.
    ///
    /// Every arm above varies a PROVIDER, and a provider row cannot express the
    /// one thing that decides whether a name is dispatchable at all — so a whole
    /// half of the snapshot's contract was going unasked about.
    private func cliRevision(_ body: String) throws -> String? {
        try capabilityAnswer(from: try stage.configured("""
        [cli.agent]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"
        \(body)

        """)).snapshotRevision
    }

    /// Each arm varies ONE thing. Every fixture names a dialect, because `kind`
    /// is required on a provider row (ADR 008 clause 8) — and the dialect arm is
    /// the one that varies it, so it supplies its own rather than taking
    /// `openAI` beside it.
    @Test(arguments: [
        ("the credential it will send",
         #"credential = "env:COWORK_RED_KEY_ONE""#,
         #"credential = "env:COWORK_RED_KEY_TWO""#),
        ("the chat resource it addresses",
         #"chat_path = "v1/chat/completions""#,
         #"chat_path = "v1/other/completions""#),
        ("the models resource it addresses",
         #"models_path = "v1/models""#,
         #"models_path = "v1/other/models""#),
    ])
    func `changes when a row changes what it does`(what: String,
                                                   before: String, after: String) throws {
        #expect(canaryIsAbsent)

        let first = try revision(of: row("\(Self.openAI)\n\(before)"))
        let second = try revision(of: row("\(Self.openAI)\n\(after)"))

        let one = try #require(first, """
        \(what): no revision came back for `\(before)`, so the configuration was refused before \
        anything was served and nothing below is about identity.
        """)
        let other = try #require(second, """
        \(what): no revision came back for `\(after)`.
        """)
        #expect(one != other, """
        two configurations differing in \(what) claim to be the same snapshot, `\(one)`. A row \
        that sends a different secret, speaks a different dialect or addresses a different \
        resource is a different contract, and a caller checking that its facts are still \
        current is told nothing changed.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `changes on the dialect alone, with every path pinned to the same words`() throws {
        // The dialect is proved HERE and nowhere else, deliberately. A `kind`
        // arm in the table above could not see the dialect FIELD and would pass
        // without it: changing `kind` also changes which paths the dialect
        // defaults to, so two rows differing only in `kind` differ in the
        // canonical line several times over, and a build that dropped the
        // dialect from the digest would keep such an arm green on the side
        // effects alone. That arm was removed rather than kept as reassurance.
        //
        // Here both rows spell out the same chat and models paths, so the
        // dialect is the ONLY thing left that differs. The dialect decides the
        // request SHAPE, which is a different contract even when both rows
        // address the same resource over the same base URL.
        #expect(canaryIsAbsent)
        let paths = """
        chat_path = "v1/chat/completions"
        models_path = "v1/models"
        """

        let compatible = try revision(of: row(paths + "\nkind = \"openai_compatible\""))
        let anthropic = try revision(of: row(paths + "\nkind = \"anthropic\""))

        let one = try #require(compatible, "no revision for the openai-compatible dialect")
        let other = try #require(anthropic, "no revision for the anthropic dialect")
        #expect(one != other, """
        two rows addressing the same paths over the same base URL, one speaking \
        `openai_compatible` and one speaking `anthropic`, produced the same revision `\(one)`. \
        The dialect decides how the request is SHAPED, so these are two contracts — and a \
        caller holding this word to check whether its facts are still current is told nothing \
        changed.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `tells a row that omits a path from one that spells out the default`() throws {
        // The case that says WHERE identity is computed. `Provider` folds an
        // omitted path into the dialect's default as it is constructed, so by
        // the time an object exists the two files are indistinguishable — and a
        // revision derived from the object cannot fail this however carefully it
        // is written. It has to be computed from what the file SAID.
        #expect(canaryIsAbsent)

        let silent = try revision(of: row(Self.openAI))
        let explicit = try revision(of: row("""
            \(Self.openAI)
            chat_path = "v1/chat/completions"
            """))

        let one = try #require(silent, "no revision for a row that omits the path")
        let other = try #require(explicit, "no revision for a row that spells the default")
        #expect(one != other, """
        a row that says nothing about its chat path and a row that spells out that dialect's \
        exact default produced the same revision, `\(one)`. They are two different files: the \
        first follows whatever the default becomes, and the second does not.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `never moves because a credential resolved to something different`() throws {
        // The other direction, and the one a build gets wrong by hashing what it
        // has to hand. A revision that moved with the VALUE would tell a caller
        // whether a secret is set, and would make one configuration file two
        // snapshots depending on who launched the server.
        #expect(canaryIsAbsent)
        let declared = row("""
            \(Self.openAI)
            credential = "env:COWORK_RED_KEY_ONE"
            """)

        let unset = try revision(of: declared)
        let one = try revision(of: declared,
                               launchedWith: ["COWORK_RED_KEY_ONE": "sk-revision-VALUE-one"])
        let another = try revision(of: declared,
                                   launchedWith: ["COWORK_RED_KEY_ONE": "sk-revision-VALUE-two"])

        #expect(unset == one && one == another, """
        the revision moved with the credential's VALUE: unset `\(unset ?? "nothing")`, \
        one `\(one ?? "nothing")`, another `\(another ?? "nothing")`. The reference is part of \
        the contract; the secret behind it is not, and a revision that carries it leaks whether \
        it is set.
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The half of the snapshot a provider row cannot express

    @Test(arguments: [
        // The one that changes which NAMES exist. A row with no `model_args` is
        // dispatched as `agent`, and `agent/some-model` is refused; declaring
        // them inverts that. Two files disagreeing here do not merely send a
        // different request — they disagree about what a caller is allowed to
        // ask for, which is the sharpest form of "a different contract".
        ("whether the row takes a model at dispatch time",
         "", #"model_args = ["-m", "{model}"]"#),
        ("which flag carries the model to the worker",
         #"model_args = ["-m", "{model}"]"#, #"model_args = ["--model", "{model}"]"#),
        ("how the model is spelled into the argument",
         #"model_args = ["-m", "{model}"]"#, #"model_args = ["-m", "openrouter/{model}"]"#),
    ])
    func `changes when a CLI row changes how it takes a model`(what: String,
                                                               before: String,
                                                               after: String) throws {
        // Every arm above this varies a `[provider.*]` row, and `model_args` is
        // a `[cli.*]` key — so the digest's CLI half was asserted on by nothing
        // here at all, and dropping the model mechanism from it left this row
        // green. The rendering was identical because the only thing that
        // changed was a field no fixture in this suite ever set.
        #expect(canaryIsAbsent)

        let first = try cliRevision(before)
        let second = try cliRevision(after)

        let one = try #require(first, """
        \(what): no revision came back for `\(before.isEmpty ? "no model_args" : before)`, so \
        the configuration was refused before anything was served and nothing below is about \
        identity.
        """)
        let other = try #require(second, "\(what): no revision came back for `\(after)`.")
        #expect(one != other, """
        two configurations differing in \(what) claim to be the same snapshot, `\(one)`. A \
        caller holding this word to decide whether their facts are still current is told \
        nothing changed, while the set of dispatchable names underneath it did.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end catalogue.the_snapshot_revision_identifies_the_row_it_answered_about
