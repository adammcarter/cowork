import Foundation
import Testing

/// The journey for the three rows ADR 011 clause 10 lands on together:
/// `capabilities.a_masked_backend_is_neither_enumerated_nor_offered`,
/// `catalogue.a_masked_backend_is_neither_listed_nor_offered` and
/// `hands.a_masked_backend_is_refused_rather_than_probed`.
///
/// **One rule, applied separately by three tool handlers — which is exactly the
/// shape a unit suite cannot hold.** The masking decision is a function in the
/// library, and `Capabilities`, `Catalogue` and `Hands` each call it for
/// themselves before they build a vocabulary. A mask that works in
/// `Capabilities` and is forgotten by one of the other two is a leak no test of
/// the mask function can see, because that test never goes through the handler
/// that forgot. Measured on this project: breaking the composition root left all
/// 830 library tests green and only a binary journey went red.
///
/// So the whole of this suite is driven through `.build/debug/cowork` over the
/// stdio a real client uses, started inside a real project directory holding a
/// real `cowork.toml`. Nothing here constructs a `Configuration` and nothing
/// hands the snapshot a selection the product does not produce for itself.
///
/// ```
///   [cli.kept]      accepted CLI, named by the profile        VISIBLE
///   [cli.flawed]    reader-refused CLI, named by the profile  VISIBLE
///   [provider.beacon]  endpoint whose model the profile names VISIBLE
///
///   [cli.hushed]    accepted CLI, not named                   MASKED
///   [cli.spurned]   reader-refused CLI, not named             MASKED
///   [provider.veiled]  endpoint the profile never names       MASKED
/// ```
///
/// The reader-refused pair is the arm that is easy to miss: a row the reader
/// would not stand behind is still INSIDE the maskable vocabulary, so an
/// implementation that filtered only the accepted rows leaks `spurned` and
/// passes everything else here. The visible half of every pair is asserted in
/// the same tests, because "mask everything" and "mask nothing" are both
/// one-line implementations and a suite holding only one half grades one of them
/// green.
///
/// Four distinct claims, and they fail in different ways:
///
/// ```
///   not enumerated   a caller asking the open question never sees the row
///   not offered      a caller who mistyped is never handed the name
///   refused as MASKED   narrowing to it is refused, and NOT as a typo —
///                    "somebody decided you may not use this" and "this does
///                    not exist" send a person to two different files
///   never reached    the endpoint is not contacted and the worker is not
///                    started, because filtering applied AFTER the probe is not
///                    filtering applied before enumeration
/// ```
///
/// The account of what this build does not act on is checked as a side door in
/// its own right. It is the one surface that can leak a masked name as a NUMBER:
/// a project shown `configuration-unimplemented-count: 4` beside two entries has
/// been told there are two more here it may not see.
///
/// Nothing here reads Swift source. Every assertion is about bytes the shipped
/// binary wrote — a tool result, a refusal, this journey's own standard-error
/// capture, a dispatch directory, or a request log belonging to a listener this
/// journey owns.
@Suite
struct AMaskedBackendIsNeverNamedByTheRunningServerJourney {
    private let stage: JourneyStage
    private let records: URL
    /// The file `hushed`'s worker writes if anything ever starts it. It holds the
    /// TASK, so a failure shows what actually reached a backend this project may
    /// not name rather than only that something did.
    private let ranMarker: String

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        ranMarker = stage.path("the-masked-worker-ran")
    }

    // MARK: The vocabulary this project may and may not use

    /// Sorted, because every one of these tools sorts its rows and its
    /// alternatives.
    private static let visibleRows = ["beacon", "flawed", "kept"]
    private static let maskedRows = ["hushed", "spurned", "veiled"]
    private static let everyConfiguredRow = ["beacon", "flawed", "hushed", "kept",
                                             "spurned", "veiled"]
    /// A name nobody configured, for the alternatives half of clause 10.
    private static let typo = "keptt"
    /// The three tools clause 10 names, spelled as they travel on the wire.
    private static let tools = ["backend_list", "backend_models", "backend_prove"]

    // MARK: The fixture

    /// The two lines a `hands` probe puts in the task. A worker parses them
    /// exactly as the shipped probe's own red set does.
    private static let parseTask = #"""
        file=$(printf '%s\n' "$1" | sed -n 's/^hands-file: //p' | head -n 1)
        nonce=$(printf '%s\n' "$1" | sed -n 's/^hands-nonce: //p' | head -n 1)
        """#

    /// A global file holding a masked and a visible row of every shape.
    ///
    /// `declare_args` is on BOTH accepted CLI rows on purpose. It is a key the
    /// format has and this build does not act on, so each row contributes one
    /// entry to the response-level account — which is the surface a masked name
    /// leaks through when nobody is watching that particular door.
    ///
    /// Both workers WRITE THE PROOF FILE a `hands` probe asks for. A masked
    /// worker that answered `not_proven` would be indistinguishable from one
    /// that was correctly never started, so the masked row's worker is one that
    /// would come back `proven` the instant anything ran it.
    private func globallyConfigured(beaconPort: Int = 1, veiledPort: Int = 1) throws
        -> [String: String]
    {
        let kept = try stage.script("kept-worker", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let hushed = try stage.script("hushed-worker", """
            printf '%s' "$1" > \(ranMarker)
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        return try stage.configured(
            stage.backend("kept", running: kept) + """
            declare_args = true

            """
                + stage.backend("hushed", running: hushed) + """
                declare_args = true

                """
                + """
                [cli.flawed]
                executable = "no-such-image-anywhere-on-this-machine"
                args = ["{task}"]
                task_delivery = "argv"

                [cli.spurned]
                executable = "no-such-image-anywhere-on-this-machine"
                args = ["{task}"]
                task_delivery = "argv"

                """
                + stage.providerRow("beacon", port: beaconPort)
                + stage.providerRow("veiled", port: veiledPort)
                + """
                [profile.narrow]
                cli = ["kept", "flawed"]
                models = ["beacon/only-model"]

                """)
    }

    /// A directory a client could be started in, holding the project file it is
    /// given — or none at all.
    private func projectDirectory(_ name: String, selecting text: String?) throws -> String {
        let directory = URL(fileURLWithPath: stage.path(name))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let text {
            try text.write(to: directory.appendingPathComponent("cowork.toml"),
                           atomically: true, encoding: .utf8)
        }
        return directory.path
    }

    /// The project this suite is about: it selects one profile, and that profile
    /// names half the machine.
    private func narrowedProject(_ name: String = "narrowed") throws -> String {
        try projectDirectory(name, selecting: #"profiles = ["narrow"]"#)
    }

    private var maskedWorkerRan: Bool { FileManager.default.fileExists(atPath: ranMarker) }

    /// What the masked worker was handed, for a failure to quote.
    private var whatReachedTheMaskedWorker: String {
        (try? String(contentsOfFile: ranMarker, encoding: .utf8)) ?? "<nothing>"
    }

    /// One `configuration-unimplemented-*` value, unframed, for every entry of
    /// that kind the answer carries.
    ///
    /// Read as whole lines rather than searched for as substrings: the account is
    /// one key per line and a `contains` over the answer could not tell an entry
    /// from a row that happens to spell the same name.
    private func accountEntries(_ key: String, in answer: String) -> [String] {
        answer.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            guard line.hasPrefix("configuration-unimplemented-\(key)-display: ") else { return nil }
            let value = String(line.dropFirst("configuration-unimplemented-\(key)-display: ".count))
            return value.trimmingCharacters(in: CharacterSet(charactersIn: "\u{2068}\u{2069}"))
        }
    }

    /// What the answer CLAIMS the account holds, as a number rather than as text.
    private func accountCount(in answer: String) -> Int? {
        answer.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix("configuration-unimplemented-count: ") }
            .flatMap { Int($0.dropFirst("configuration-unimplemented-count: ".count)) }
    }

    // MARK: Enumeration — the open question, asked of one process

    @Test func `no tool the running server offers names a backend this project may not use`()
        throws
    {
        // The three tools are asked in ONE session on purpose: "every tool
        // answers through the same selection" is a claim about one process, and
        // three sessions could not catch two of them disagreeing.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()
        let project = try narrowedProject()

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in .call(id: 3, "backend_models", [:]) },
            // `hands` takes a required backend and never enumerates (ADR 016
            // clause 13 forbids fleet tools), so the visible row is what it is
            // asked about here. It is also the CONTROL for the whole test: a
            // server that refused everything would satisfy every assertion below
            // about what is absent.
            { _ in .call(id: 4, "backend_prove", ["backend": "kept"]) },
        ], environment: environment)

        let capabilities = CapabilityAnswer(try #require(outcome.replies[2],
                                                         "capabilities answered nothing at all"))
        let catalogue = CatalogueAnswer(try #require(outcome.replies[3],
                                                     "catalogue answered nothing at all"))
        let hands = try #require(outcome.replies[4], "hands answered nothing at all")

        #expect(capabilities.backends == Self.visibleRows, """
            the running server enumerated \(capabilities.backends) for a project whose own \
            cowork.toml selects `narrow`, which names \(Self.visibleRows) and nothing else: \
            \(capabilities.raw.prefix(900))
            """)
        #expect(catalogue.backends == Self.visibleRows, """
            catalogue listed \(catalogue.backends) under the same selection, in the same process. \
            Two tools of one server disagreeing about what a project may see is worse than either \
            being wrong alone: \(catalogue.raw.prefix(900))
            """)
        #expect(!hands.isError, """
            hands refused the one accepted CLI row this project's own profile NAMES, so masking \
            here is not narrowing anything — it is refusing everything, and every absence \
            asserted below is an absence of an answer rather than of a leak: \(hands.text)
            """)

        // The whole response, and not only the rows a reader could parse out of
        // it. A masked name reaching a caller in a diagnostic, a rejection
        // reason or a line this suite's reader does not recognise is the same
        // disclosure as a row — clause 10 says the name does not appear in that
        // project, not that it does not appear in a field.
        for masked in Self.maskedRows {
            #expect(!capabilities.raw.contains(masked), """
                `\(masked)` is configured globally, this project's profile does not name it, and \
                `capabilities` put the name in front of the project anyway: \
                \(capabilities.raw.prefix(900))
                """)
            #expect(!catalogue.raw.contains(masked), """
                `catalogue` put `\(masked)` in front of a project that may not use it: \
                \(catalogue.raw.prefix(900))
                """)
            #expect(!hands.text.contains(masked), """
                `hands` named `\(masked)` while answering about a different backend entirely: \
                \(hands.text.prefix(900))
                """)
            #expect(!outcome.standardError.contains(masked), """
                the server wrote `\(masked)` on its standard error while serving this project. A \
                name kept out of every tool result and then logged is still a name this project \
                was not supposed to learn: \(outcome.standardError.prefix(900))
                """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `a project directory with no file of its own still sees every backend`() throws {
        // The control that stops "enumerate nothing" passing everything above.
        // A project with no `profiles` key sees everything the user authorised
        // (ADR 012 clause 4), and that is the common case — masking costs
        // nothing where nobody asked for it.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()
        let project = try projectDirectory("bare", selecting: nil)

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in .call(id: 3, "backend_models", [:]) },
        ], environment: environment)

        let capabilities = CapabilityAnswer(try #require(outcome.replies[2],
                                                         "capabilities answered nothing at all"))
        let catalogue = CatalogueAnswer(try #require(outcome.replies[3],
                                                     "catalogue answered nothing at all"))

        #expect(capabilities.backends == Self.everyConfiguredRow, """
            a project directory holding no cowork.toml was narrowed to \(capabilities.backends). \
            No file is not an empty selection: it means every backend the user authorised
            """)
        #expect(catalogue.backends == Self.everyConfiguredRow, """
            catalogue narrowed an unfiltered project to \(catalogue.backends)
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: The account, which can leak a name as a number

    @Test func `the account of what this build does not act on names and counts no masked row`()
        throws
    {
        // The side door. `configuration-unimplemented-*` is a response-level
        // block rather than a row, so a build that filtered its ROWS correctly
        // and left this alone reports `cli.hushed.declare_args` to a project that
        // may not name `hushed` at all — and reports `spurned` by name beside its
        // rejection reason.
        //
        // The COUNT is asserted beside the entries because it is the leak that
        // survives every name being removed: a project shown four entries' worth
        // of count beside two entries has been told there are two more here it
        // may not see.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()

        let narrowed = CapabilityAnswer(try #require(try conversing(
            in: try narrowedProject(), [
                { _ in .initialize },
                { _ in .initialized },
                { _ in .call(id: 2, "backend_list", [:]) },
            ], environment: environment).replies[2], "capabilities answered nothing at all"))
        let unfiltered = CapabilityAnswer(try #require(try conversing(
            in: try projectDirectory("bare-account", selecting: nil), [
                { _ in .initialize },
                { _ in .initialized },
                { _ in .call(id: 2, "backend_list", [:]) },
            ], environment: environment).replies[2], "capabilities answered nothing at all"))

        // The CONTROL first: without it every assertion below is satisfied by a
        // build that reports no account at all.
        #expect(accountEntries("key", in: unfiltered.raw)
            == ["cli.hushed.declare_args", "cli.kept.declare_args"], """
            an unfiltered project was not told about both keys this build does not act on, so \
            there is no account here for masking to have to filter: \
            \(accountEntries("key", in: unfiltered.raw))
            """)
        #expect(accountEntries("backend", in: unfiltered.raw) == ["flawed", "spurned"], """
            an unfiltered project was not told about both rows this build cannot run: \
            \(accountEntries("backend", in: unfiltered.raw))
            """)
        let unfilteredCount = accountCount(in: unfiltered.raw).map(String.init) ?? "no"
        #expect(accountCount(in: unfiltered.raw) == 4, """
            the unfiltered account claims \(unfilteredCount) entries beside four: \
            \(unfiltered.raw.prefix(500))
            """)

        #expect(accountEntries("key", in: narrowed.raw) == ["cli.kept.declare_args"], """
            the account handed this project \(accountEntries("key", in: narrowed.raw)). An entry \
            naming `cli.hushed.declare_args` puts a masked backend's name back into an \
            enumeration it was deliberately kept out of, through a door nobody was watching: \
            \(narrowed.raw.prefix(500))
            """)
        #expect(accountEntries("backend", in: narrowed.raw) == ["flawed"], """
            the account named \(accountEntries("backend", in: narrowed.raw)) as rows this build \
            cannot run. `spurned` is one of them and this project may not use it: \
            \(narrowed.raw.prefix(500))
            """)
        let narrowedCount = accountCount(in: narrowed.raw).map(String.init) ?? "no"
        #expect(accountCount(in: narrowed.raw) == 2, """
            the account claims \(narrowedCount) entries beside the two it named. The count is over \
            what was REPORTED, never over the whole snapshot: a number larger than the list under \
            it tells this project exactly how many backends it is not allowed to hear about: \
            \(narrowed.raw.prefix(500))
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: Narrowing — refused as MASKED, and never as a typo

    @Test(arguments: tools, maskedRows)
    func `every tool refuses a masked name as masked and offers only what this project may use`(
        tool: String, masked: String
    ) throws {
        // One rule, asserted once per tool, because each of the three applies it
        // for itself. A cartesian product rather than three copies: a suite with
        // three hand-written tests is a suite where the fourth tool arrives with
        // no test at all.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()

        let outcome = try conversing(in: try narrowedProject(), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, tool, ["backend": masked]) },
        ], environment: environment)
        let reply = try #require(outcome.replies[2], "`\(tool)` answered nothing at all")

        #expect(reply.isError, """
            `\(tool)` ANSWERED for `\(masked)`, which this project's own cowork.toml masks away. \
            The row is a fact about the machine that this project was not supposed to be able to \
            read: \(reply.text.prefix(900))
            """)
        #expect(reply.text.contains("maskedBackend"), """
            `\(tool)` refused `\(masked)`, but not as a masking decision. "somebody decided you \
            may not use this" and "this does not exist" have different fixes and send a person to \
            two different files: \(reply.text)
            """)
        #expect(reply.text.contains(masked), """
            the refusal does not name what was asked about, so a caller narrowing several names \
            cannot tell which of them was the masked one: \(reply.text)
            """)
        #expect(reply.text.contains("kept"), """
            the refusal offers this project nowhere to go next. A project told only "no" has to \
            guess what it may name instead: \(reply.text)
            """)
        for other in Self.maskedRows where other != masked {
            #expect(!reply.text.contains(other), """
                the refusal for one masked name handed over `\(other)` — another name this \
                project may not use. This is the half of clause 10 that says a masked backend \
                "does not appear as an alternative in that project": \(reply.text)
                """)
        }
        #expect(canaryIsAbsent)
    }

    @Test(arguments: tools)
    func `every tool offers a mistyped name only the backends this project may use`(tool: String)
        throws
    {
        // THE LEAK, and the one that needs no privilege at all to reach. The
        // caller mistyped, so nothing is being narrowed to and no row is
        // rendered — and a refusal that hands over the whole configured
        // vocabulary teaches this project that `veiled` exists by getting one
        // character wrong.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()

        let outcome = try conversing(in: try narrowedProject(), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, tool, ["backend": Self.typo]) },
        ], environment: environment)
        let reply = try #require(outcome.replies[2], "`\(tool)` answered nothing at all")

        #expect(reply.isError, """
            `\(tool)` answered a name nobody configured rather than refusing it: \
            \(reply.text.prefix(900))
            """)
        #expect(reply.text.contains("unknownBackend"), """
            a typo has to stay a typo — that is the refusal whose fix is in the caller's own \
            request, and reporting it as anything else sends them to the wrong file: \(reply.text)
            """)
        for visible in Self.visibleRows {
            #expect(reply.text.contains(visible), """
                the alternatives left out `\(visible)`, which this project's profile names. A \
                refusal that narrows past the grant is a project unable to find the backends it \
                was actually given: \(reply.text)
                """)
        }
        for masked in Self.maskedRows {
            #expect(!reply.text.contains(masked), """
                `\(tool)` offered a mistyping caller `\(masked)` — a backend configured globally \
                and masked here. Clause 10: a masked backend "does not appear as an alternative \
                in that project, even if globally configured": \(reply.text)
                """)
        }
        #expect(canaryIsAbsent)
    }

    // MARK: hands — the tool whose answer is not a description but a WORKER

    @Test func `hands starts no worker and records no dispatch for a backend this project masks`()
        throws
    {
        // `hands` is the one tool here whose unmasked answer does not describe a
        // backend, it RUNS one. So "was it refused" is not the whole claim: what
        // matters is that no dispatch was started on behalf of a project that may
        // not name the row, and a spawn is a disclosure no later refusal takes
        // back.
        //
        // Both halves in one session, and the visible row second. Without it a
        // server that started nothing for anybody satisfies every absence here.
        //
        // The store is counted BETWEEN the two calls, from inside the step that
        // sends the second: the visible row really does record a dispatch, so a
        // count taken after the session would be satisfied by a masked row that
        // recorded one too.
        #expect(canaryIsAbsent)
        let environment = try globallyConfigured()
        let before = dispatchDirectories(under: records)
        var afterTheMaskedCall: [URL] = []

        let outcome = try conversing(in: try narrowedProject(), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_prove", ["backend": "hushed"]) },
            { _ in
                afterTheMaskedCall = dispatchDirectories(under: records)
                return .call(id: 3, "backend_prove", ["backend": "kept"])
            },
        ], environment: environment)

        let masked = try #require(outcome.replies[2], "hands answered nothing about the masked row")
        #expect(masked.isError, """
            hands answered about `hushed` for a project that cannot see it: \
            \(masked.text.prefix(900))
            """)
        // THE LIE, named separately, because it is what an unmasked `hands`
        // actually produces rather than what one might imagine it produces.
        // Measured here by removing this tool's own filter: nothing ran, because
        // `Dispatcher` masks too — and the answer came back `hands: not_proven`
        // with `hands-attempt-1: not_run(not_run)`. `not_proven` is documented as
        // "it ran, and no such file came back", so a project merely forbidden a
        // row is told the backend is broken and sent to fix a worker that is
        // working perfectly well for everybody else. That is the silent
        // degradation ADR 016 clause 4 forbids, wearing an attempt line.
        #expect(!masked.text.contains("hands: not_proven"), """
            hands reported `not_proven` for `hushed`, which this project may not name. Nothing \
            was dispatched, so the attempt lines describe a run that never happened and the row \
            reads as a broken backend rather than as a decision somebody made about this \
            project: \(masked.text.prefix(900))
            """)
        // Two witnesses to the spawn itself. Neither fires on this tool's own
        // filter alone — `Dispatcher` masks as well, so removing only the filter
        // above leaves both green — and they are here because they are the only
        // things that can see a build where BOTH layers went.
        #expect(!maskedWorkerRan, """
            hands RAN the masked backend. It is a tool that dispatches, so a refusal arriving \
            after the probe is no refusal at all. What reached the worker: \
            \(whatReachedTheMaskedWorker)
            """)
        #expect(afterTheMaskedCall.count == before.count, """
            hands wrote \(afterTheMaskedCall.count - before.count) dispatch director(ies) for a \
            masked row. A record is written before any spawn is attempted, so this counts the \
            dispatch whatever the spawn then did: \
            \(afterTheMaskedCall.map(\.lastPathComponent))
            """)

        // THE CONTROL, in the SAME process.
        let permitted = try #require(outcome.replies[3], "hands answered nothing about the visible row")
        #expect(!permitted.isError, """
            hands refused the row this project's own profile names, so nothing above distinguishes \
            masking from a server that refuses everything: \(permitted.text)
            """)
        #expect(permitted.text.contains("hands: proven"), """
            the visible row's worker wrote the file it was asked for and hands did not say so, so \
            "the masked worker never ran" is a claim about a probe that never runs anything: \
            \(permitted.text.prefix(900))
            """)
        #expect(dispatchDirectories(under: records).count > afterTheMaskedCall.count, """
            hands answered for a visible accepted CLI row without recording a dispatch at all, so \
            "a masked row records none" is a claim about nothing
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: Applied BEFORE enumeration — a claim about work that must not happen

    @Test func `no endpoint this project may not name is contacted by any tool that probes`()
        throws
    {
        // A masked endpoint dropped from the rendering AFTER its probe would
        // still have had cowork open a connection to a host on this project's
        // behalf. That is invisible in the rendered text and visible here,
        // because both listeners belong to this journey and record every byte
        // that reaches them.
        //
        // The second phase is what makes the first mean anything: a stub that
        // never bound and a stub that bound and was never contacted produce the
        // same empty log, and only a project that DOES reach it tells them apart.
        #expect(canaryIsAbsent)
        let beacon = try StubEndpoint(stage, named: "masking-beacon",
                                      replying: modelsResponse(rawIDs: ["only-model"]),
                                      servingUpTo: 4)
        let veiled = try StubEndpoint(stage, named: "masking-veiled",
                                      replying: modelsResponse(rawIDs: ["only-model"]),
                                      servingUpTo: 2)
        try beacon.start()
        defer { beacon.stop() }
        try veiled.start()
        defer { veiled.stop() }
        let environment = try globallyConfigured(beaconPort: beacon.port, veiledPort: veiled.port)

        let narrowed = try conversing(in: try narrowedProject(), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in .call(id: 3, "backend_models", [:]) },
        ], environment: environment)

        let listing = CatalogueAnswer(try #require(narrowed.replies[3],
                                                   "catalogue answered nothing at all"))
        #expect(listing.backends == Self.visibleRows, """
            the narrowed listing is \(listing.backends), so this test is not standing on the \
            arrangement it thinks it is: \(listing.raw.prefix(600))
            """)
        // THE CONTROL, and it is what "was not contacted" is measured against.
        // A build that contacted NOTHING satisfies the assertion below, and this
        // is the only thing that tells that apart from masking.
        //
        // At least one rather than exactly two: `nc -l` serves a connection and
        // relists, and a second request arriving inside that gap is refused by
        // the KERNEL. Measured here — capabilities' probe landed and catalogue's
        // listing came back `connection_refused` — so an exact count would be
        // this journey asserting on its own fixture's relist timing.
        #expect(beacon.request.count >= 1, """
            nothing reached the visible endpoint's listener at all, so this journey is measuring \
            a stub rather than cowork: \(beacon.trouble)
            """)
        #expect(veiled.request.count == 0, """
            an endpoint this project's profile does not name was contacted \
            \(veiled.request.count) time(s). Filtering applied after the probe is not filtering \
            applied before enumeration, and a connection cowork opened on this project's behalf \
            is not taken back by leaving the row out of the answer: \(veiled.request.summary)
            """)

        // THE CONTROL: the same listener, the same configuration, a project that
        // masks nothing.
        _ = try conversing(in: try projectDirectory("bare-endpoint", selecting: nil), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: environment)

        #expect(veiled.request.count >= 1, """
            a project that masks nothing did not reach the second endpoint either, so the empty \
            log above says nothing about masking — it says this listener was never reachable: \
            \(veiled.trouble)
            """)
        #expect(canaryIsAbsent)
    }
}
