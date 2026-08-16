import Foundation
import Testing

/// `configuration-snapshot-revision` is the word quoted in every `status` reply
/// as the identity of the configuration a dispatch ran under — and it
/// canonicalised a `[cli.*]` row as its name, its executable, its session driver
/// and its model arguments alone.
///
/// **REPRODUCED against the built binary, 2026-08-16, by driving the shipped
/// `cowork` over stdio.** Four pairs of configuration files, each differing in
/// exactly one key of one CLI row:
///
/// ```
///   args = ["{task}"]        vs  ["run", "{task}"]        cw-snapshot-1-52667441b5076057  both
///   task_delivery = "argv"   vs  "stdin_raw"              cw-snapshot-1-52667441b5076057  both
///   output = "raw"           vs  "json_field"             cw-snapshot-1-52667441b5076057  both
///   verdict = "exit_code"    vs  "declared_result"        cw-snapshot-1-52667441b5076057  both
///   model_args (the control) vs  ["-m", "{model}"]        …6057  vs  …f2d3d6f7b72b280f
/// ```
///
/// The control is what makes the other four a finding rather than a guess: the
/// canonical rendering demonstrably COULD move, and simply did not for these.
///
/// Each of the four decides what the worker is asked to do, not how the file is
/// spelled. `args` is what the process is actually run with; `task_delivery` is
/// how the prompt reaches the process at all; `output` decides how the answer is
/// read out of the worker's bytes; `verdict` decides what counts as success in
/// the first place. A fingerprint blind to all four is worse than none, because
/// it is served as though it meant something — two configurations asking a
/// worker for entirely different work claimed to be one snapshot, to a caller
/// using the word to decide whether the facts it holds are still current.
///
/// **THE CREDENTIAL PAIR, added 2026-08-16, and the asymmetry it closes.** The
/// same function's `[provider.*]` block already digests the credential
/// REFERENCE, and says in its own comment why: two files naming different
/// credentials are two snapshots. A `[cli.*]` row carries the same pair —
/// `credential` says where cowork READS the secret, `credential_env` says which
/// child-environment key it is WRITTEN under — and both were invisible to the
/// derivation, one line away from the provider block that covered them. Two CLI
/// configurations handing a worker a different secret, or the same secret under
/// a different variable, therefore claimed to be one snapshot. The pair decides
/// which authority the worker acts with and which name it finds it by, so a row
/// whose pair moved is asking for different work in the strongest sense there
/// is: the same command, run as somebody else.
///
/// **THE REFERENCE AND NEVER THE VALUE**, which is the third test below rather
/// than a comment. A digest is opaque, so nothing about looking at one says
/// whether a secret went into it — but the CONSEQUENCE is observable from
/// outside: two servers holding the same file, whose environments hold different
/// secrets under the named variable, must say the same word. A build that
/// digested what the reference resolves to fails exactly there, and a resolved
/// secret in a digest is a secret in a sink it may not enter (ADR 006 clause 4).
///
/// **WHY THIS SUITE IS NOT CIRCULAR.** It never greps the canonical string and
/// never asserts on the digest's contents. Either would restate the
/// implementation back to itself, and would stay green against a build that
/// mentioned a field without letting it decide anything. What it asserts is the
/// OBSERVABLE CONSEQUENCE a caller actually has — two files that ask for
/// different work get different words — which is exactly what stops being true
/// when the rule breaks, and which no build can satisfy by merely naming the
/// field somewhere.
///
/// It is also a JOURNEY rather than a unit test on purpose. Identity is derived
/// from what the snapshot HOLDS, so a fixture building a `Descriptor` by hand
/// would skip the configuration reader — the layer where a key becomes part of
/// the snapshot at all — and could pass against a build that never read the key.
/// Every revision below comes from a whole cowork process reading a whole file.
//: @use-case:dispatch.configuration.the_snapshot_revision_covers_what_a_cli_row_asks_the_worker_to_do
@Suite
struct TheSnapshotRevisionCoversWhatACLIRowAsksForJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The settled `[cli.*]` row every arm starts from, one key to a line.
    ///
    /// Keyed rather than spelled out twice per case, because a case that writes
    /// two whole rows can differ in two places by accident and then passes on
    /// the wrong difference — which is the exact fault that once let a `kind`
    /// arm in the sibling provider journey pass while the dialect was absent
    /// from the digest, on the side effects alone. Here a case names ONE key,
    /// and the only line that can move is that key's.
    private static let settledRow: [(key: String, line: String)] = [
        ("args", #"args = ["{task}"]"#),
        ("task_delivery", #"task_delivery = "argv""#),
        ("output", #"output = "raw""#),
        ("verdict", #"verdict = "exit_code""#),
        // Both halves of the credential pair, because the reader refuses a row
        // that declares one without the other — so neither can be varied from a
        // settled row that carries only the other one.
        ("credential", #"credential = "env:AGENT_TOKEN""#),
        ("credential_env", #"credential_env = "AGENT_TOKEN""#),
    ]

    /// The name the settled row reads its secret from, and a value for it. The
    /// value exists only so the secrecy case below has something that COULD
    /// leak: nothing in `capabilities` resolves a CLI row's credential, so a
    /// build that digested the reference alone never reads it.
    private static let secretVariable = "AGENT_TOKEN"

    /// The revision of the settled row with at most one key's line replaced,
    /// from one whole cowork process reading one whole configuration file.
    ///
    /// `holding` puts values into the ENVIRONMENT of the cowork process rather
    /// than into its configuration file, which is the only way to vary what a
    /// reference resolves to while keeping the file byte-identical.
    private func revision(in stage: JourneyStage? = nil,
                          varying change: (key: String, line: String)? = nil,
                          holding secrets: [String: String] = [:]) throws -> String? {
        let body = Self.settledRow.map { entry in
            guard let change, change.key == entry.key else { return entry.line }
            return change.line
        }.joined(separator: "\n")
        var environment = try (stage ?? self.stage).configured("""
        [cli.agent]
        executable = "/bin/sh"
        \(body)

        """)
        for (key, value) in secrets { environment[key] = value }
        return try capabilityAnswer(from: environment).snapshotRevision
    }

    /// One case per key, so the set does not rot one arm at a time. Four
    /// near-duplicate tests would let three keep passing while the fourth was
    /// quietly deleted; one table over the field set makes a missing key a
    /// missing row in a list somebody has to look at.
    @Test(arguments: [
        ("what the process is actually run with",
         "args", #"args = ["run", "{task}"]"#),
        ("how the prompt reaches the process",
         "task_delivery", #"task_delivery = "stdin_raw""#),
        ("how the answer is read out of what the worker printed",
         "output", #"output = "json_field""#),
        ("what counts as success at all",
         "verdict", #"verdict = "declared_result""#),
        // The credential pair, on the same rule the `[provider.*]` block one
        // line away already keeps. The REFERENCE moves here and the secret does
        // not appear anywhere: what changes is which credential the row names.
        ("which credential the row hands the worker",
         "credential", #"credential = "env:OTHER_TOKEN""#),
        // The other half, and it is a genuinely different fact rather than a
        // second spelling of the first: the same secret, written into the
        // worker's environment under a different name, is a worker that finds
        // it somewhere else — or does not find it at all.
        ("which environment key the worker's secret arrives under",
         "credential_env", #"credential_env = "AGENT_ALT_TOKEN""#),
    ])
    func `changes when a CLI row changes what it asks the worker to do`(
        what: String, key: String, altered: String
    ) throws {
        #expect(canaryIsAbsent)

        let settled = try revision()
        let changed = try revision(varying: (key, altered))

        let one = try #require(settled, """
        \(what): no revision came back for the settled row, so the configuration was refused \
        before anything was served and nothing below is about identity.
        """)
        let other = try #require(changed, """
        \(what): no revision came back for `\(altered)`.
        """)
        #expect(one != other, """
        two configurations differing only in \(what) — `\(key)` — claim to be the same \
        snapshot, `\(one)`. This is not a difference in how a file is written: the worker is \
        launched with different arguments, handed its prompt a different way, read a different \
        way, or judged by a different rule. A caller holding this word to decide whether its \
        facts are still current is told nothing changed while everything the row does did.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `gives two files asking for the same work the same revision`() throws {
        // THE OTHER HALF, and the cases above are worthless without it. "Two
        // different files, two different words" is satisfied perfectly by a
        // build that digests a nonce, a clock reading or the file's own
        // pathname — and such a build would destroy the feature while passing
        // every case above it. A revision has to be a function of the CONTENT.
        //
        // Two stages, so the two files sit at two different absolute paths with
        // two different record roots and identical bytes. Anything the digest
        // took from where the file lives, rather than from what it says, fails
        // here.
        #expect(canaryIsAbsent)
        let here = try JourneyStage()
        let there = try JourneyStage()

        let first = try revision(in: here)
        let second = try revision(in: there)

        let one = try #require(first, "no revision came back for the settled row")
        let other = try #require(second, "no revision came back for its identical twin")
        #expect(one == other, """
        two byte-identical configurations, written to two different paths, claim to be two \
        snapshots: `\(one)` and `\(other)`. A revision that moves when nothing about the \
        contract moved is not an identity — it tells a caller its facts are stale every time it \
        asks, which makes the word useless exactly as fast as a constant would.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `names the credential a row points at and never the secret behind it`() throws {
        // THE HALF THAT KEEPS THE CASE ABOVE HONEST. "A different credential is
        // a different revision" is satisfied by a build that digests what the
        // reference RESOLVES to — and such a build would put a live secret into
        // a word cowork prints in every `status` reply, which is the one place
        // ADR 006 clause 4 says a resolved value may never go.
        //
        // A digest is opaque, so no assertion on the word itself can tell which
        // of the two went in. The CONSEQUENCE can: two servers holding the same
        // configuration file, whose environments hold different secrets under
        // the name that file points at, must say the same word. Only a build
        // that read the value fails here.
        #expect(canaryIsAbsent)
        let here = try JourneyStage()
        let there = try JourneyStage()

        let first = try revision(in: here, holding: [Self.secretVariable: "sk-one-11111111"])
        let second = try revision(in: there, holding: [Self.secretVariable: "sk-two-22222222"])

        let one = try #require(first, "no revision came back for the settled row")
        let other = try #require(second, "no revision came back for its twin holding another secret")
        #expect(one == other, """
        two servers holding the SAME configuration, differing only in what the credential it names \
        resolves to, claim to be two snapshots: `\(one)` and `\(other)`. The revision therefore \
        moves with a secret's value, which means the secret is inside a word cowork quotes in \
        every reply — and a caller is told its facts went stale because somebody rotated a key \
        that the configuration it is checking never mentioned.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.configuration.the_snapshot_revision_covers_what_a_cli_row_asks_the_worker_to_do
