//: @use-case:capabilities.a_key_this_build_does_not_act_on_is_named_in_the_answer
@testable import CoworkKit
import Foundation
import Testing

/// **A key cowork read and acted on by nobody is only honest if somebody is
/// told.**
///
/// `Configuration.Unimplemented` exists for exactly one reason, and its own
/// doc comment says it: "never silently dropped either, because a key the user
/// wrote and cowork ignored looks exactly like one that worked". The reader
/// records every such key faithfully — `isolate`, a lonely `standing_file`, a
/// lonely `continuation_field`, anything in `cliKeysNotYetBuilt`, and a whole
/// row it cannot run at all.
///
/// Measured 2026-08-13: `.unimplemented` is read NOWHERE in `Sources/`. The
/// only readers in the repository are the library's own tests. So the whole
/// mechanism is a fact cowork keeps to itself:
///
/// ```
///   the user writes      declare_args = ["--yes"]
///   the reader records   .key(table: "cli.zen", named: "declare_args")
///   cowork answers       (nothing at all)
///   the user believes    the key works
/// ```
///
/// `capabilities` is where it belongs, because `capabilities` is the tool that
/// exists to report EVIDENCE about the loaded snapshot before anything is
/// dispatched — and "this key of yours does nothing" is exactly that shape of
/// fact. It is reported at RESPONSE level, beside
/// `configuration-snapshot-revision`, because it is a fact about the SNAPSHOT
/// and not about any one backend row.
///
/// ## The grammar these tests pin
///
/// ```
///   configuration-snapshot-revision: cw-snapshot-1-…
///   configuration-unimplemented-count: 4
///   configuration-unimplemented-backend-display: ⟨FSI⟩grok⟨PDI⟩
///   configuration-unimplemented-backend-reason-display: ⟨FSI⟩executable = …⟨PDI⟩
///   configuration-unimplemented-key-display: ⟨FSI⟩cli.zen.declare_args⟨PDI⟩
///   configuration-unimplemented-parsed-but-not-performed-display: ⟨FSI⟩cli.zen.isolate⟨PDI⟩
///   …
///
///   backend-display: ⟨FSI⟩grok⟨PDI⟩
///   …
/// ```
///
/// Four decisions are load-bearing and each has its own test below:
///
/// ```
///   a KEY per kind          a caller branches on which of the three kinds this
///                           is without reading English, exactly as
///                           `Refused.message` and `Standing.claim` already let
///                           it. One key carrying an English discriminator
///                           would be a third grammar in one file.
///
///   a COUNT, always         including `0`. This file's own doctrine, twice
///                           over: "Said plainly rather than implied" and "so
///                           absence is never something a caller has to
///                           interpret". A caller that has to infer zero from
///                           silence cannot tell it from a build that forgot.
///
///   every value RENDERED    rows here are joined by a BLANK LINE, so an
///                           unrendered value carrying a newline forges fields
///                           and whole rows in the one surface a caller uses to
///                           decide what to run. `because` is the dangerous one:
///                           it embeds the executable spelling somebody wrote in
///                           a file. `backend-id` is the deliberate bare
///                           exception and stays the only one.
///
///   the COUNT is the        an entry withheld from a project must not be
///   REPORTED entries        counted for it either, or the number itself is a
///                           side channel saying "there is one you may not see".
/// ```
///
/// ## The profile decision, and what it costs
///
/// A masked backend is neither enumerated nor offered (commit `aa5619d`,
/// ADR 011 clause 10). An unimplemented entry that named `cli.<masked>.declare_args`
/// would put a masked backend's name back into an enumeration through a side
/// door, so an entry ATTRIBUTABLE to a backend this project's profile masks is
/// not reported and not counted. Entries that name no backend are always
/// reported.
///
/// **Attribution is exact, and that is worth stating rather than assuming.**
/// Every `.key` and `.parsedButNotPerformed` the reader produces is built by
/// concatenation — `let source = "cli.\(name)"` — so the backend a table names
/// is recoverable from it losslessly for ANY name, including one holding a dot.
/// `.backend` carries the name directly. An entry whose table is not a `cli.`
/// one names no backend, and there is no third shape.
///
/// **The half that cannot come from a file.** No producer in `Sources/` today
/// records an entry outside `cli.*` — the `[retention]` table's four values are
/// all performed, and every other producer is a `[cli.*]` row. So the
/// "names no backend" arm is the one place here that hand-builds an
/// `Unimplemented` rather than reading one out of TOML, and it says so at the
/// test. Everything else in this suite comes out of the shipped reader.
///
/// **And the rule is unreachable from the product today.** `Sources/Cowork`
/// constructs its `Configuration` with `Configuration.read(source:)` and never
/// sets a `ProfileSelection`, so `selection` is `.absent` in the shipped binary
/// and no profile masks anything there yet. These two arms pin the rule at the
/// layer that owns it — `Capabilities.rendered` is what reads
/// `configuration.selection` — and cannot be lifted to a journey until the
/// binary joins the project file. That is a gap in the product, not in the test.
///
/// Nothing here reads Swift source; every assertion is on rendered output. No
/// endpoint is contacted — the probe is injected and records an issue if it is
/// ever called — and no fixture holds a real secret.
@Suite
struct AKeyThisBuildDoesNotActOnIsNamedInTheAnswerTests {

    // MARK: The wire keys, spelled once

    /// The count, which is present on every answer.
    static let countKey = "configuration-unimplemented-count"
    /// One key per kind, so a caller branches on the KIND without reading
    /// English. Exactly one of these lines is emitted per reported entry, which
    /// is what makes the count checkable against the entries.
    static let keyEntry = "configuration-unimplemented-key-display"
    static let parsedEntry = "configuration-unimplemented-parsed-but-not-performed-display"
    static let backendEntry = "configuration-unimplemented-backend-display"
    /// A DETAIL of the entry above it rather than an entry of its own: the
    /// reader's own words about why a whole row cannot run. It does not count.
    static let backendReason = "configuration-unimplemented-backend-reason-display"

    private static let entryKeys = [keyEntry, parsedEntry, backendEntry]

    // MARK: The fixtures, every one of them read by the shipped reader

    /// One row holding all three kinds of unbuilt key, beside one whole row the
    /// reader will not stand behind.
    ///
    /// `declare_args` is in `cliKeysNotYetBuilt`, so it is a `.key`. `isolate`
    /// and a LONELY `standing_file` are both read faithfully into the descriptor
    /// and then performed by nobody, so both are `.parsedButNotPerformed` — the
    /// worst kind to leave unsaid, because the row looks implemented from every
    /// angle except the one that matters. `tools/grok` is relative, which
    /// `ExecutableResolution` refuses on every machine with no dependence on
    /// what happens to sit on this one's search path, so `grok` is a `.backend`.
    private static let fourKindsFile = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    declare_args = ["--yes"]
    standing_file = "/tmp/cowork-tests-standing-notes.md"

    [cli.zen.isolate]
    var = "COWORK_TESTS_HOME"

    [cli.grok]
    executable = "tools/grok"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    /// The control fixture: a file where this build acts on every key in it.
    ///
    /// Without it, "report every entry" is satisfied by a build that reports
    /// every entry AND several that do not exist, and `0` is never asserted at
    /// all — which is the one value a build is most likely to express as
    /// silence.
    private static let nothingUnbuiltFile = """
    [cli.plain]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    """

    /// A masked and a visible row of BOTH shapes an entry can be attributed by:
    /// a `.key` whose table names the row, and a `.backend` whose case names it
    /// directly. An implementation that filtered only the first leaks `spurned`
    /// and passes everything else here.
    private static let maskedBesideVisibleFile = """
    [cli.kept]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    declare_args = ["--yes"]

    [cli.hushed]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    declare_args = ["--yes"]

    [cli.flawed]
    executable = "tools/flawed"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.spurned]
    executable = "tools/spurned"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.narrow]
    cli = ["kept", "flawed"]
    """

    /// The three fixtures, and how many entries a project looking at each of
    /// them is entitled to be told about.
    enum Fixture: CaseIterable, CustomStringConvertible, Sendable {
        /// Every kind at once, seen by a project with no profile selection.
        case fourKinds
        /// A file this build acts on completely.
        case nothingUnbuilt
        /// The masked fixture as the project that selected `narrow` sees it:
        /// `kept`'s key and `flawed`'s row, and neither of the two it may not
        /// name.
        case narrowed

        var description: String {
            switch self {
            case .fourKinds: "four kinds of unbuilt key"
            case .nothingUnbuilt: "a file this build acts on completely"
            case .narrowed: "a project whose profile masks two of the four"
            }
        }

        var entriesReported: Int {
            switch self {
            case .fourKinds: 4
            case .nothingUnbuilt: 0
            case .narrowed: 2
            }
        }
    }

    // MARK: Loading, through the reader the product ships

    private func read(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("the configuration under test did not load at all: \(error)")
            throw error
        }
    }

    /// The same file as a PROJECT sees it, having selected these profiles.
    ///
    /// A project selects and never declares (ADR 012 clause 1), and the reader
    /// takes the selection from the project's own file — so it is applied here
    /// rather than written into the global one, which is the only arrangement
    /// that is actually the product's.
    private func selecting(_ names: [String], in file: Configuration) -> Configuration {
        Configuration(backends: file.backends, unrunnableBackends: file.unrunnableBackends,
                      configuredExecutables: file.configuredExecutables,
                      providers: file.providers,
                      declaredProviderPaths: file.declaredProviderPaths,
                      profiles: file.profiles, selection: .selecting(names),
                      unimplemented: file.unimplemented, retention: file.retention)
    }

    /// The same configuration with one more entry in its account, for the one
    /// arm no TOML file can currently express.
    private func adding(_ entry: Configuration.Unimplemented,
                        to file: Configuration) -> Configuration {
        Configuration(backends: file.backends, unrunnableBackends: file.unrunnableBackends,
                      configuredExecutables: file.configuredExecutables,
                      providers: file.providers,
                      declaredProviderPaths: file.declaredProviderPaths,
                      profiles: file.profiles, selection: file.selection,
                      unimplemented: (file.unimplemented + [entry]).sorted(),
                      retention: file.retention)
    }

    private func configuration(_ fixture: Fixture) throws -> Configuration {
        switch fixture {
        case .fourKinds: try read(Self.fourKindsFile)
        case .nothingUnbuilt: try read(Self.nothingUnbuiltFile)
        case .narrowed: selecting(["narrow"], in: try read(Self.maskedBesideVisibleFile))
        }
    }

    // MARK: Asking

    /// An obvious fake, never even put on a wire: no fixture in this suite
    /// declares a provider, so nothing ever asks.
    private struct NoProviderIsConfigured: Credentials {
        func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
            Issue.record("""
                a credential reference was resolved for a configuration holding no provider at \
                all: \(reference.name)
                """)
            return nil
        }
    }

    /// `capabilities`, with the endpoint probe replaced by one that fails the
    /// test if anything reaches it. Reporting what a FILE said must not become a
    /// reason to open a connection.
    private func rendering(of configuration: Configuration,
                           narrowedTo backend: String? = nil) async throws -> String {
        let capabilities = Capabilities(configuration: configuration) { provider, _ in
            Issue.record("an endpoint was contacted: \(provider.baseURL)")
            return EndpointRelay.Received(status: nil, body: Data(),
                                          oversize: false, faultCode: nil)
        }
        return try await capabilities.rendered(narrowedTo: backend,
                                               credentials: NoProviderIsConfigured())
    }

    // MARK: Reading an answer

    /// Every `key: value` an answer carries, keyed at the START OF A LINE and
    /// nowhere else.
    ///
    /// The anchoring is the whole point rather than tidiness. A correctly
    /// rendered hostile value keeps its forged text — `configuration-unimplemented-count: 99`
    /// and all — INSIDE one display line, so a search for that text as a
    /// substring finds it in a perfectly safe answer. What distinguishes safe
    /// from forged is whether the text ever begins a line of its own.
    private func lines(of answer: String) -> [(key: String, value: String)] {
        answer.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            return (key: String(line[line.startIndex..<colon]), value: value)
        }
    }

    /// Every value carried under this key, in the order the answer rendered
    /// them, with the renderer's own FSI…PDI frame stripped from each.
    ///
    /// Every value, never the first: two entries of one kind is the ordinary
    /// case, and a reader that saw only the first would grade a build that
    /// dropped the rest as green.
    private func values(of key: String, in answer: String) -> [String] {
        lines(of: answer).filter { $0.key == key }.map { unframed($0.value) }
    }

    /// The CONTENT of a display value: one renderer-owned isolate frame
    /// stripped when both halves are there. A claim about the frame itself
    /// asserts on the raw value instead.
    private func unframed(_ value: String) -> String {
        var scalars = Array(value.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\u{2068}", scalars.last == "\u{2069}"
        else { return value }
        scalars.removeFirst()
        scalars.removeLast()
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// The entries, as (kind, path) pairs in the order they were rendered.
    private func entries(in answer: String) -> [(kind: String, named: String)] {
        lines(of: answer)
            .filter { Self.entryKeys.contains($0.key) }
            .map { (kind: $0.key, named: unframed($0.value)) }
    }

    /// The count, as the answer states it — and a recorded failure when the
    /// answer states nothing, because that is the defect this whole suite is
    /// about and it should be named the same way every time.
    private func reportedCount(in answer: String) throws -> Int {
        let stated = values(of: Self.countKey, in: answer)
        guard stated.count == 1, let count = Int(stated[0]) else {
            Issue.record("""
                the answer carries \(stated.count) `\(Self.countKey):` lines. There must be exactly \
                one, on every answer, `0` included — a caller that has to infer "nothing was \
                skipped" from silence cannot tell it apart from a build that forgot to say. \
                The answer: \(answer.prefix(600))
                """)
            throw AccountMissing.notOnTheWire
        }
        return count
    }

    private enum AccountMissing: Error { case notOnTheWire }

    /// Every backend identifier the answer enumerated, in rendered order.
    private func enumerated(in answer: String) -> [String] {
        lines(of: answer).filter { $0.key == "backend-id" }.map(\.value)
    }

    // MARK: Every kind is named

    /// Each of the three kinds, and the exact path each is expected to name.
    ///
    /// The path is the one the user would look for in their own file:
    /// `cli.zen.declare_args` is where that key IS. A `.backend` names the row
    /// rather than a key, because the whole row is what cannot run.
    private static let everyEntryOfTheFourKindsFile: [(String, String)] = [
        (Self.backendEntry, "grok"),
        (Self.keyEntry, "cli.zen.declare_args"),
        (Self.parsedEntry, "cli.zen.isolate"),
        (Self.parsedEntry, "cli.zen.standing_file"),
    ]

    @Test(arguments: everyEntryOfTheFourKindsFile)
    func `every kind of key the reader could not act on is named in the answer`(
        field: String, path: String
    ) async throws {
        let configuration = try configuration(.fourKinds)
        // The premise, stated rather than assumed: the reader really did record
        // these four, so what follows is about a fact cowork holds and does not
        // pass on — never about a fixture that stopped producing one.
        try #require(configuration.unimplemented.count == 4, """
            the fixture stopped recording four unimplemented entries, so this test would prove \
            nothing about reporting them: \(configuration.unimplemented)
            """)

        let answer = try await rendering(of: configuration)

        #expect(values(of: field, in: answer).contains(path), """
            the answer never says `\(field): \(path)`. The user wrote that key, cowork read it, \
            recorded that it does nothing, and told nobody — which is exactly what makes an \
            ignored key look like one that worked. The answer: \(answer.prefix(800))
            """)
    }

    @Test func `the entries come back in one stable order a caller can compare between reads`()
        async throws
    {
        // `Configuration.unimplemented` is already sorted at construction, so
        // order costs nothing to keep — and a build rendering from a dictionary
        // or a set would hand a caller a different answer from one read to the
        // next about a file that never changed.
        let answer = try await rendering(of: try configuration(.fourKinds))

        let rendered = entries(in: answer)
        #expect(rendered.map(\.kind) == Self.everyEntryOfTheFourKindsFile.map(\.0)
            && rendered.map(\.named) == Self.everyEntryOfTheFourKindsFile.map(\.1), """
            the entries came back as \(rendered), and the snapshot's own order is \
            \(Self.everyEntryOfTheFourKindsFile). Two reads of one file must say the same thing \
            in the same order, or a caller diffing them sees a change nobody made
            """)
    }

    // MARK: The count

    @Test(arguments: Fixture.allCases)
    func `the count says how many entries came back, and says zero out loud`(fixture: Fixture)
        async throws
    {
        let answer = try await rendering(of: try configuration(fixture))

        let count = try reportedCount(in: answer)
        #expect(count == fixture.entriesReported, """
            \(fixture) was answered with `\(Self.countKey): \(count)`, and \
            \(fixture.entriesReported) entries are reportable for it: \(answer.prefix(800))
            """)
        // The count and the entries are two statements of one fact, and a
        // caller can check them against each other — so they must never
        // disagree. It matters most on the masked fixture: a count of 4 beside
        // 2 entries is the number itself telling a project "there are two here
        // you may not see", which is the leak the masking rule exists to close
        // wearing a different shape.
        #expect(count == entries(in: answer).count, """
            the answer states \(count) and carries \(entries(in: answer).count) entries. The count \
            is the number of entries actually reported, never a wider total a caller has to \
            interpret: \(answer.prefix(800))
            """)
    }

    // MARK: Where it sits

    @Test func `the whole account sits at response level and never inside a backend row`()
        async throws
    {
        // It is a fact about the SNAPSHOT, and rows are facts about backends. A
        // `.key` on `cli.zen` folded into zen's row would also have nowhere to
        // put an entry that names no backend at all, and would leave the count
        // meaning something different in every row it appeared in.
        let answer = try await rendering(of: try configuration(.fourKinds))
        _ = try reportedCount(in: answer)

        let blocks = answer.components(separatedBy: "\n\n")
        let first = try #require(blocks.first, "the answer is empty")
        #expect(values(of: Self.countKey, in: first).count == 1, """
            the count is not in the same block as `configuration-snapshot-revision`. Both are \
            statements about the whole snapshot, and rows are separated from it by a blank line: \
            \(answer.prefix(800))
            """)
        #expect(entries(in: first).count == 4, """
            \(entries(in: first).count) of the four entries are in the response-level block: \
            \(answer.prefix(800))
            """)
        for block in blocks.dropFirst() {
            #expect(!lines(of: block)
                .contains(where: { $0.key.hasPrefix("configuration-unimplemented") }), """
                    a backend row carries a `configuration-unimplemented-…` line. The account \
                    belongs beside the snapshot revision, not inside a row: \(block.prefix(400))
                    """)
        }
    }

    @Test func `narrowing to one backend does not change what the configuration says it did not do`()
        async throws
    {
        // `configuration-snapshot-revision` does not narrow either, and for the
        // same reason: a `configuration-…` fact is about the file this server is
        // serving from. A count that shrank when a caller narrowed would mean
        // two different things on two calls, and a caller comparing them would
        // read a change that did not happen.
        let configuration = try configuration(.fourKinds)
        let whole = try await rendering(of: configuration)
        let narrowed = try await rendering(of: configuration, narrowedTo: "zen")

        try #require(enumerated(in: narrowed) == ["zen"], """
            the narrowing did not narrow, so this proves nothing: \(narrowed.prefix(400))
            """)
        #expect(try reportedCount(in: narrowed) == 4, """
            narrowing to one backend changed the count. The account is the SNAPSHOT's, and a \
            caller narrowing to `zen` is exactly the caller who most needs to be told that \
            `cli.zen.declare_args` does nothing: \(narrowed.prefix(800))
            """)
        #expect(entries(in: narrowed).map(\.named) == entries(in: whole).map(\.named), """
            a narrowed answer accounts for \(entries(in: narrowed).map(\.named)) and the whole \
            snapshot for \(entries(in: whole).map(\.named))
            """)
    }

    // MARK: Rendering, which is the security half

    /// A configured spelling built to manufacture a field and a whole row.
    ///
    /// It is the executable of a row the reader will refuse, so it travels into
    /// `.backend(named:because:)` as the reader's own reason — a free string
    /// somebody wrote in a file, arriving in a line-oriented grammar whose rows
    /// are separated by a blank line.
    ///
    /// ```
    ///   executable = "tools/forged\nconfiguration-unimplemented-count: 99\nbackend-id: forged"
    ///
    ///   configuration-unimplemented-backend-reason: executable = tools/forged
    ///   configuration-unimplemented-count: 99      ← a second count, and a lie
    ///   backend-id: forged (not absolute, …)       ← a backend nobody configured
    /// ```
    private static let forgedSpelling =
        "tools/forged\n\(Self.countKey): 99\nbackend-id: forged"

    /// The same, escaped for the TOML basic string it is written into. The
    /// escape is spelled here so the fixture and the expectation cannot drift:
    /// what the file holds is a two-character `\n`, and what the reader must
    /// produce is one real newline.
    private static var forgingFile: String {
        """
        [cli.plain]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [cli.forger]
        executable = "\(Self.forgedSpelling.replacingOccurrences(of: "\n", with: "\\n"))"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """
    }

    @Test func `a configured value engineered to forge a line renders inert and forges nothing`()
        async throws
    {
        let configuration = try read(Self.forgingFile)
        // The premise, and it is the half that would otherwise fail silently: a
        // TOML reader that stopped decoding `\n` would make this fixture a
        // harmless one-line string, and the test would go green having proved
        // nothing about a newline it never carried.
        let reason = try #require(configuration.unrunnableBackends["forger"], """
            the fixture stopped being a refused row, so no reason travels into the account at \
            all: \(configuration.unrunnableBackends)
            """)
        try #require(reason.contains("\n"), """
            the reason carries no newline, so there is nothing here to forge with: \(reason.debugDescription)
            """)

        let answer = try await rendering(of: configuration)

        // One entry, one count. A forged second count line is the whole attack:
        // a caller reading the first would believe ninety-nine keys were
        // ignored, or reading the last that one was.
        #expect(values(of: Self.countKey, in: answer) == ["1"], """
            the answer carries \(values(of: Self.countKey, in: answer)) counts. A configured \
            value manufactured one of them: \(answer.prefix(800))
            """)
        #expect(!enumerated(in: answer).contains(where: { $0.hasPrefix("forged") }), """
            a value out of a configuration file put a backend into the caller's list of backends. \
            This is the one surface a caller uses to decide what to run: \
            \(enumerated(in: answer))
            """)
        // And the value is not merely dropped: the row IS unrunnable, the reason
        // IS the reader's, and a caller is entitled to both. What may not happen
        // is the reason arriving as structure.
        #expect(values(of: Self.backendEntry, in: answer) == ["forger"], """
            the row this build cannot run is not named in the account at all: \(answer.prefix(800))
            """)
        let reported = values(of: Self.backendReason, in: answer)
        #expect(reported.count == 1 && reported.first?.contains("tools/forged") == true, """
            the reader's own reason did not travel, so a user is told a row cannot run and never \
            told why: \(answer.prefix(800))
            """)
    }

    // MARK: The profile

    @Test(arguments: ["hushed", "spurned"])
    func `an entry belonging to a backend the profile masks is neither named nor counted`(
        masked: String
    ) async throws {
        // ADR 011 clause 10 through a side door. `hushed` is masked and holds an
        // unbuilt KEY; `spurned` is masked and is a whole row the reader
        // refused — the two shapes an entry can be attributed by, and an
        // implementation handling only the first leaks the second.
        let configuration = try configuration(.narrowed)
        try #require(configuration.unimplemented.count == 4, """
            the fixture stopped holding an entry for each of the four rows: \
            \(configuration.unimplemented)
            """)

        let answer = try await rendering(of: configuration)
        _ = try reportedCount(in: answer)

        #expect(!entries(in: answer).contains(where: { $0.named.contains(masked) }), """
            the account names `\(masked)`, which this project's profile does not name. An \
            unimplemented entry is not a doorway back into an enumeration a masked backend was \
            deliberately kept out of: \(entries(in: answer))
            """)
    }

    @Test func `an entry the profile leaves visible is still named beside the masked ones it hides`()
        async throws
    {
        // THE CONTROL, and it is what stops "report nothing" grading green above.
        // Both visible shapes: `kept`'s unbuilt key and `flawed`'s unrunnable
        // row. Masking that swallowed these would be masking gone past hiding
        // what the project may not use into hiding what it may.
        let answer = try await rendering(of: try configuration(.narrowed))
        _ = try reportedCount(in: answer)

        #expect(values(of: Self.keyEntry, in: answer) == ["cli.kept.declare_args"], """
            the account lost the unbuilt key of a row this project's profile names: \
            \(answer.prefix(800))
            """)
        #expect(values(of: Self.backendEntry, in: answer) == ["flawed"], """
            the account lost the unrunnable row this project's profile names: \(answer.prefix(800))
            """)
    }

    @Test func `an entry that names no backend at all survives the narrowest profile`() async throws {
        // The other half of the masking decision, and the one that keeps it from
        // being "report less when a profile exists". An entry outside `cli.*`
        // is attributable to no backend, so no masking decision can be about it,
        // so it is always reported.
        //
        // HAND-BUILT, deliberately and uniquely in this suite: no producer in
        // `Sources/` records an entry outside `cli.*` today — `[retention]`'s
        // four values are all performed and every other producer is a `[cli.*]`
        // row — so there is no TOML that expresses this. The layer under test is
        // still the right one: this rule lives in the rendering, not in the
        // reader.
        let narrowed = try configuration(.narrowed)
        let configuration = adding(.key(table: "retention", named: "a_key_nobody_acts_on"),
                                   to: narrowed)

        let answer = try await rendering(of: configuration)

        #expect(values(of: Self.keyEntry, in: answer).contains("retention.a_key_nobody_acts_on"),
                """
                an entry belonging to no backend was dropped because a profile was selected. A \
                profile decides which BACKENDS a project may see; it says nothing about a key in \
                a table that names none: \(answer.prefix(800))
                """)
        #expect(try reportedCount(in: answer) == 3, """
            the count does not agree with the two visible backend entries plus the one that names \
            no backend: \(answer.prefix(800))
            """)
    }

    // MARK: What must not change

    @Test func `the answer still opens with its snapshot revision and still carries every row`()
        async throws
    {
        // THE CONTROL for everything above. A new response-level block is a
        // change to the one grammar `status` and `list` share, and the two ways
        // to get it wrong are putting it before the provenance line or letting
        // it break the blank line that separates rows.
        let configuration = try configuration(.fourKinds)
        let answer = try await rendering(of: configuration)

        let first = try #require(answer.split(separator: "\n").first)
        #expect(String(first)
            == "configuration-snapshot-revision: \(Capabilities.snapshotRevision(of: configuration))",
            """
            the answer no longer opens with the snapshot both the admission facts and the frozen \
            pathnames came from: \(answer.prefix(400))
            """)
        #expect(enumerated(in: answer) == ["grok", "zen"], """
            the rows themselves changed: \(enumerated(in: answer))
            """)
        let admissions = lines(of: answer).filter { $0.key == "configuration-admission" }
        #expect(admissions.map(\.value) == ["rejected", "accepted"], """
            a row's admission verdict changed. The reader's verdict is reported VERBATIM and a \
            second opinion here could contradict the configuration this server serves from: \
            \(answer.prefix(800))
            """)
        #expect(values(of: "configuration-rejection-display", in: answer).count == 1, """
            the refused row stopped carrying the reader's own reason: \(answer.prefix(800))
            """)
    }
}
//: @use-case:end capabilities.a_key_this_build_does_not_act_on_is_named_in_the_answer
