@testable import CoworkKit
import Foundation
import Testing

/// ADR 011 clause 10, on the three tools that ENUMERATE: "Profile filtering is
/// applied before enumeration. A backend masked by the selected profiles is not
/// dispatchable and does not appear as an alternative in that project, even if
/// globally configured."
///
/// `dispatch` already honours it — `Dispatcher` asks `visibleCLIBackends()` and
/// `visibleModels()` before it resolves a name, refuses a masked one as
/// `maskedBackend`, and offers only visible alternatives. `capabilities`,
/// `catalogue` and `hands` build their vocabulary straight from
/// `backends.keys`, `unrunnableBackends.keys` and `providers`, and filter none
/// of it. So a project that cannot dispatch to a backend can still read its
/// row, its endpoint, its models listing, and — worst — be handed its name as a
/// suggestion when it mistypes something else.
///
/// ```
///   dispatch      visible ∪ visibleModels  →  masked names refused, never offered
///   capabilities  every configured key     →  masked names enumerated and offered
///   catalogue     every configured key     →  masked names listed and offered
///   hands         every configured key     →  masked names answered and offered
/// ```
///
/// **`hands` is the one that ends in a false statement rather than a leak.**
/// Measured while writing this suite: a masked accepted CLI row does NOT run a
/// worker, because `hands` dispatches through `Dispatcher` and the dispatcher
/// already masks. What happens instead is that the refusal is swallowed as a
/// failed attempt, and the row comes back
///
/// ```
///   hands: not_proven
///   hands-basis: dispatch
///   hands-attempt-1: not_run(not_run)
/// ```
///
/// — which reads "it was dispatched and no file came back" about a backend that
/// was never dispatched to at all. `not_proven` is documented as "it ran, and no
/// such file came back", and a project told that about a row it merely may not
/// use has been told the backend is broken. That is the silent degradation ADR
/// 016 clause 4 forbids, wearing an attempt line.
///
/// **The leak that matters most is the alternatives list.** A row a project may
/// not name is still a fact about the machine, and the one surface that hands it
/// over unasked is the "did you mean" list a refusal carries. That is the half of
/// clause 10 written down separately, and it is what this suite pins hardest.
///
/// Three claims are made about a masked row, and they are different claims:
///
/// ```
///   not enumerated   a caller asking the open question never sees the row
///   not offered      a caller who mistyped is never handed the name
///   refused as MASKED   narrowing to it is refused, and NOT as a typo —
///                    "somebody decided you may not use this" and "this does
///                    not exist" send a person to two different files
/// ```
///
/// **The refusal case these tests need does not exist yet.** `Capabilities`,
/// `Catalogue` and `Hands` each declare `Refused.unknownBackend` and nothing
/// else, so a masked narrowing is asserted here through the refusal's own
/// caller-facing text — which every one of those types already documents as the
/// thing "a caller can branch on without reading English" — rather than through
/// a case that has still to be written. What is pinned is that the refusal is
/// NOT the unknown-name one and does not leak the masked siblings; the spelling
/// of the new case is the builder's.
///
/// Nothing here reads Swift source. Every assertion is about rendered output, a
/// thrown refusal, or a seam that was or was not touched. No endpoint is
/// contacted: the probe and the listing request are both injected, and the only
/// credentials in the fixture are obvious fakes.
@Suite
struct AMaskedBackendIsNeitherEnumeratedNorOfferedTests {

//: @use-case:capabilities.a_masked_backend_is_neither_enumerated_nor_offered

    // MARK: The fixture

    /// One global file holding a masked and a visible row of every shape a
    /// snapshot has: an accepted CLI row, a row the reader refused, and an
    /// endpoint provider.
    ///
    /// The refused pair is the arm that is easy to miss.
    /// `Configuration.resolvedVisibility()` builds its CLI catalogue from
    /// `backends.keys.union(unrunnableBackends.keys)`, so a row the reader would
    /// not stand behind is INSIDE the maskable vocabulary — a profile can name
    /// it, and a profile that does not name it masks it. An implementation that
    /// filtered only the accepted rows would leak `spurned` and pass every other
    /// test in this file.
    ///
    /// The two providers sit on different ports so the injected probe can say
    /// which of them was contacted; nothing listens on either, and nothing ever
    /// tries.
    private static let globalFile = """
    [cli.kept]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.hushed]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.flawed]
    executable = "no-such-image-anywhere-on-this-machine"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.spurned]
    executable = "no-such-image-anywhere-on-this-machine"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [provider.beacon]
    base_url = "http://127.0.0.1:51101/v1"
    kind = "openai_compatible"
    credential = "env:COWORK_FAKE_BEACON_KEY"

    [provider.veiled]
    base_url = "http://127.0.0.1:51102/v1"
    kind = "openai_compatible"
    credential = "env:COWORK_FAKE_VEILED_KEY"

    [profile.narrow]
    cli = ["kept", "flawed"]
    models = ["beacon/only-model"]
    """

    /// Every configured row, and whether `[profile.narrow]` makes it visible.
    ///
    /// The false-positive arms are in the SAME list on purpose. "Mask
    /// everything" and "mask nothing" are both single-line implementations, and
    /// a suite holding only the masked half would grade the first of them green.
    private static let everyRow: [(String, Bool)] = [
        ("kept", true),      // accepted CLI, named by the profile
        ("hushed", false),   // accepted CLI, not named
        ("flawed", true),    // reader-refused CLI, named by the profile
        ("spurned", false),  // reader-refused CLI, not named
        ("beacon", true),    // endpoint whose model the profile names
        ("veiled", false),   // endpoint the profile never names
    ]

    /// Sorted, because every one of these tools already sorts its rows and its
    /// alternatives.
    private static let visibleRows = ["beacon", "flawed", "kept"]
    private static let maskedRows = ["hushed", "spurned", "veiled"]
    private static let everyConfiguredRow = ["beacon", "flawed", "hushed", "kept",
                                             "spurned", "veiled"]

    /// A name nobody configured, for the alternatives half of clause 10.
    private static let typo = "keptt"

    private func configured(_ toml: String = globalFile) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so no profile could be applied to it: \
                \(error)
                """)
            throw error
        }
    }

    /// The same file as a PROJECT sees it, having selected these profiles.
    ///
    /// A project selects and never declares (ADR 012 clause 1), and the reader
    /// takes the selection from the project's own `./cowork.toml` — so it is
    /// applied here rather than written into the global file, which is the only
    /// arrangement that is actually the product's.
    private func selecting(_ names: [String], in file: Configuration) -> Configuration {
        Configuration(backends: file.backends, unrunnableBackends: file.unrunnableBackends,
                      configuredExecutables: file.configuredExecutables,
                      providers: file.providers,
                      declaredProviderPaths: file.declaredProviderPaths,
                      profiles: file.profiles, selection: .selecting(names),
                      unimplemented: file.unimplemented, retention: file.retention)
    }

    /// The fixture, as the project that selected `narrow` sees it.
    private var narrowed: Configuration {
        get throws { selecting(["narrow"], in: try configured()) }
    }

    /// Every shape is present and is the shape this suite thinks it is. A
    /// fixture that quietly stopped holding a reader-refused row would make the
    /// hardest arm of clause 10 pass by having nothing to fail on.
    private func requireEveryShape(_ configuration: Configuration) throws {
        try #require(configuration.backends.keys.sorted() == ["hushed", "kept"], """
            the fixture stopped holding one accepted CLI row the profile names and one it does \
            not: \(configuration.backends.keys.sorted())
            """)
        try #require(configuration.unrunnableBackends.keys.sorted() == ["flawed", "spurned"], """
            the fixture stopped holding reader-refused rows, so the arm that proves a REJECTED \
            row is inside the maskable vocabulary has nothing to fail on: \
            \(configuration.unrunnableBackends.keys.sorted())
            """)
        try #require(configuration.providers.keys.sorted() == ["beacon", "veiled"], """
            the fixture stopped holding one endpoint the profile reaches and one it does not: \
            \(configuration.providers.keys.sorted())
            """)
    }

    // MARK: Reading an answer

    /// Every `backend-id` an answer carries, in the order it rendered them.
    ///
    /// The identifier line rather than the display line: `backend-display` is
    /// escaped presentation text, and a comparison belongs on the raw name.
    private func enumerated(in answer: String) -> [String] {
        answer.split(separator: "\n", omittingEmptySubsequences: false)
            .compactMap { line in
                guard line.hasPrefix("backend-id: ") else { return nil }
                return String(line.dropFirst("backend-id: ".count))
            }
    }

    /// One `key: value` an answer carries. The whole grammar of these three
    /// tools is one key per line, so a field is read as a field rather than
    /// looked for as a substring.
    private func field(_ key: String, in answer: String) -> String? {
        answer.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix("\(key): ") }
            .map { String($0.dropFirst("\(key): ".count)) }
    }

    // MARK: The seams, which say what was NOT done

    /// Records which endpoint was contacted and which credential reference was
    /// unlocked, and answers everything the same way.
    ///
    /// "Filtering is applied BEFORE enumeration" is a claim about work that does
    /// not happen: a project that may not name a backend must not cause cowork
    /// to open a connection to it or to go looking for its key. That is
    /// invisible in the rendered text and visible here.
    private final class Watcher: Credentials, @unchecked Sendable {
        private let lock = NSLock()
        private var contacted: [String] = []
        private var unlocked: [String] = []
        private let body: Data

        init(body: String = #"{"data":[{"id":"only-model"}]}"#) {
            self.body = Data(body.utf8)
        }

        /// An obvious fake. No test in this repository holds a real secret, and
        /// this one is never even put on a wire — the probe is injected.
        func value(of reference: CredentialReference) throws(CredentialFault) -> String? {
            lock.withLock { unlocked.append(reference.name) }
            return "not-a-real-secret-for-\(reference.name)"
        }

        func answer(_ provider: Provider, _ credential: String?) -> EndpointRelay.Received {
            let host = URLComponents(string: provider.baseURL).map {
                ($0.host ?? "") + ($0.port.map { ":\($0)" } ?? "")
            } ?? ""
            lock.withLock { contacted.append(host) }
            return EndpointRelay.Received(status: 200, body: body,
                                          oversize: false, faultCode: nil)
        }

        var contactedHosts: Set<String> { lock.withLock { Set(contacted) } }
        var unlockedReferences: Set<String> { lock.withLock { Set(unlocked) } }
    }

    private func capabilities(_ configuration: Configuration,
                              watching watcher: Watcher) -> Capabilities {
        Capabilities(configuration: configuration) { provider, credential in
            watcher.answer(provider, credential)
        }
    }

    private func catalogue(_ configuration: Configuration,
                           watching watcher: Watcher) -> Catalogue {
        Catalogue(configuration: configuration) { provider, credential in
            watcher.answer(provider, credential)
        }
    }

    /// `hands`, its process seam replaced by a ledger, and whether a dispatch
    /// was ever started.
    ///
    /// `hands` is the one tool here whose unmasked answer does not describe a
    /// backend but RUNS one, so "was it refused" is not the whole claim — what
    /// matters is that no dispatch was started on behalf of a project that may
    /// not name the row. A record is written before any spawn is attempted, so
    /// counting writes answers that whatever the spawn then did.
    private struct HandsStage {
        let hands: Hands
        private let records: DispatchRecordsSpy

        init(_ configuration: Configuration) {
            records = DispatchRecordsSpy()
            let registry = Registry(records: records, owner: Epoch.minted())
            let control = RecordingProcessControl()
            // Refusing the spawn is what keeps this fast AND honest. A recorded
            // worker that never exits would hold each attempt for its whole
            // sixty-second bound; a real one would put this suite's subject —
            // masking — behind a process. A dispatch that fails before a worker
            // starts is returned immediately, and it is still a dispatch that
            // was started.
            control.willRefuseToSpawn()
            hands = Hands(
                configuration: configuration,
                dispatcher: Dispatcher(configuration: configuration, registry: registry,
                                       control: control,
                                       events: { RecordingProcessEventSource() },
                                       workspaces: WorkspacesStub()),
                registry: registry,
                maxAttempts: 1)
        }

        var dispatchesStarted: Int { records.writes.count }
    }

    private func hands(_ configuration: Configuration) -> HandsStage {
        HandsStage(configuration)
    }

    // MARK: capabilities · enumeration

    @Test(arguments: everyRow)
    func `capabilities enumerates a configured row exactly when the profile makes it visible`(
        backend: String, visible: Bool
    ) async throws {
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        let answer = try await capabilities(configuration, watching: watcher)
            .rendered(credentials: watcher)
        let rows = enumerated(in: answer)

        #expect(rows.contains(backend) == visible, visible ? """
            `\(backend)` is named by this project's profile and no row for it came back, so \
            filtering has gone past masking into hiding what the project may actually use. \
            Enumerated: \(rows)
            """ : """
            `\(backend)` is configured globally and this project's profile does not name it, and \
            `capabilities` enumerated it anyway. ADR 011 clause 10: a masked backend "does not \
            appear as an alternative in that project, even if globally configured". Enumerated: \
            \(rows)
            """)
    }

    @Test func `capabilities enumerates every configured row for a project that selects no profiles`()
        async throws
    {
        // The control, and it is what stops "enumerate nothing" passing the arms
        // above. A project with no `profiles` key sees everything the user
        // authorised (ADR 012 clause 4), and that is the common case — masking
        // costs nothing where nobody asked for it.
        let configuration = try configured()
        try requireEveryShape(configuration)
        let watcher = Watcher()

        let answer = try await capabilities(configuration, watching: watcher)
            .rendered(credentials: watcher)

        #expect(enumerated(in: answer).sorted() == Self.everyConfiguredRow, """
            a project that selected no profiles at all lost rows it is entitled to see. An absent \
            selection means everything the user authorised, never a narrower set applied quietly: \
            \(enumerated(in: answer).sorted())
            """)
    }

    // MARK: The two selections that are not a list of names

    @Test(arguments: Tool.allCases)
    func `a project whose selection is explicitly empty is enumerated nothing`(tool: Tool)
        async throws
    {
        // ADR 012 clause 4, and the measured defect the matrix already cites:
        // "legacy Config.mask returns every provider on an empty selection".
        // Absent and empty are different values all the way from the file — no
        // `profiles` key means everything the user authorised, `profiles = []`
        // means nothing — and an enumeration that collapses them is a project
        // asking for nothing and quietly receiving the whole machine.
        let configuration = selecting([], in: try configured())
        let watcher = Watcher()

        let rows = try await enumerated(by: tool, of: configuration, watching: watcher)

        #expect(rows.isEmpty, """
            `\(tool)` answered a project that asked for nothing with \(rows). An empty selection \
            is a decision somebody made, and it is the one selection that must not be able to \
            read as "everything"
            """)
    }

    @Test(arguments: Tool.allCases)
    func `a project whose selection names no declared profile is refused rather than served`(
        tool: Tool
    ) async throws {
        // The other half, and the more dangerous one: a project's own typo may
        // never WIDEN what that project reaches. `ProfileResolution` refuses an
        // unknown profile name by throwing, `Dispatcher` turns that into
        // `unusableConfiguration`, and an enumeration that swallowed it would
        // serve the whole configuration to a project whose selection nobody
        // could resolve.
        //
        // WHAT IS PINNED IS THAT IT DOES NOT ANSWER, deliberately not the
        // wording: none of these three types has a case for it yet, and which
        // one they gain is the builder's.
        let configuration = selecting(["nosuchprofile"], in: try configured())
        let watcher = Watcher()

        do {
            let rows = try await enumerated(by: tool, of: configuration, watching: watcher)
            Issue.record("""
                `\(tool)` served a project whose profile selection cannot be resolved at all, \
                answering with \(rows). A configuration cowork cannot resolve is a reason to \
                refuse, never a reason to serve a set of backends and say nothing about it
                """)
        } catch {
            // Any refusal will do. What may not happen is an answer.
        }
        #expect(watcher.contactedHosts.isEmpty, """
            an endpoint was contacted on behalf of a project whose selection could not be \
            resolved: \(watcher.contactedHosts)
            """)
    }

    /// The three tools clause 10 names, so one rule is stated once rather than
    /// three times with three chances to drift.
    enum Tool: CaseIterable, CustomStringConvertible, Sendable {
        case capabilities, catalogue, hands

        var description: String {
            switch self {
            case .capabilities: "capabilities"
            case .catalogue: "catalogue"
            case .hands: "hands"
            }
        }
    }

    /// What one tool answers about a whole snapshot, as the backend identifiers
    /// it rendered.
    ///
    /// `hands` takes a required `backend` and never enumerates (ADR 016 clause
    /// 13 forbids fleet tools), so it is asked about one visible row: an answer
    /// there is the same leak an extra row is on the other two.
    private func enumerated(by tool: Tool, of configuration: Configuration,
                            watching watcher: Watcher) async throws -> [String] {
        switch tool {
        case .capabilities:
            enumerated(in: try await capabilities(configuration, watching: watcher)
                .rendered(credentials: watcher))
        case .catalogue:
            enumerated(in: try await catalogue(configuration, watching: watcher)
                .rendered(credentials: watcher))
        case .hands:
            enumerated(in: try await hands(configuration).hands.rendered(for: "kept"))
        }
    }

    // MARK: capabilities · narrowing

    @Test(arguments: everyRow)
    func `capabilities answers for a visible row and refuses a masked one as masked`(
        backend: String, visible: Bool
    ) async throws {
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        do {
            let answer = try await capabilities(configuration, watching: watcher)
                .rendered(narrowedTo: backend, credentials: watcher)
            #expect(visible, """
                narrowing to `\(backend)` was answered with its row. This project's profile does \
                not name it, so the row is a fact about the machine that this project was not \
                supposed to be able to read: \(answer.prefix(400))
                """)
            #expect(enumerated(in: answer) == [backend], """
                a narrowed answer carries exactly the row asked about: \(enumerated(in: answer))
                """)
        } catch let refusal as Capabilities.Refused {
            #expect(!visible, """
                narrowing to `\(backend)` was refused, and this project's profile names it. A \
                project cannot be refused the rows it was granted: \(refusal.message)
                """)
            if case .unknownBackend = refusal {
                Issue.record("""
                    a masked `\(backend)` was refused as an UNKNOWN name. "somebody decided you \
                    may not use this" and "this does not exist" have different fixes and send a \
                    person to two different files — the distinction `Dispatcher.Failure` already \
                    keeps between `maskedBackend` and `noSuchBackend`: \(refusal.message)
                    """)
            }
            #expect(refusal.message.contains(backend), """
                the refusal does not name what was asked about, so a caller cannot tell which of \
                several names was the masked one: \(refusal.message)
                """)
            #expect(refusal.message.contains("kept"), """
                the refusal offers the caller nowhere to go next. A project told only "no" has to \
                guess what it may name instead: \(refusal.message)
                """)
            for other in Self.maskedRows where other != backend {
                #expect(!refusal.message.contains(other), """
                    the refusal for a masked name handed over `\(other)` — another name this \
                    project may not use. This is the half of clause 10 that says a masked backend \
                    "does not appear as an alternative in that project": \(refusal.message)
                    """)
            }
        }
    }

    // MARK: capabilities · the alternatives a typo is handed

    @Test func `capabilities offers only visible rows as alternatives for a name nobody configured`()
        async throws
    {
        // THE LEAK. The caller mistyped, so nothing is being narrowed to and no
        // row is rendered — and the refusal hands over the whole configured
        // vocabulary anyway, masked rows included. A project that may not name
        // `veiled` learns it exists by getting one character wrong.
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        do {
            let answer = try await capabilities(configuration, watching: watcher)
                .rendered(narrowedTo: Self.typo, credentials: watcher)
            Issue.record("a name outside the vocabulary was answered rather than refused: \(answer)")
        } catch let refusal as Capabilities.Refused {
            guard case let .unknownBackend(named, configured) = refusal else {
                Issue.record("""
                    a name nobody configured was refused as something other than an unknown name. \
                    A typo has to stay a typo — that is the refusal whose fix is in the caller's \
                    own request: \(refusal.message)
                    """)
                return
            }
            #expect(named == Self.typo)
            #expect(configured == Self.visibleRows, """
                the alternatives offered for a typo name backends this project may not use. Every \
                one of \(Self.maskedRows) is configured globally and masked here, and clause 10 \
                says a masked backend "does not appear as an alternative in that project": \
                \(configured)
                """)
        }
        #expect(watcher.contactedHosts.isEmpty, "a refused call contacted an endpoint")
    }

    @Test func `capabilities offers every configured row as an alternative when no profile is selected`()
        async throws
    {
        // The control for the leak: an unfiltered project's typo still gets the
        // whole vocabulary, because there is nothing masking any of it.
        let configuration = try configured()
        let watcher = Watcher()

        do {
            _ = try await capabilities(configuration, watching: watcher)
                .rendered(narrowedTo: Self.typo, credentials: watcher)
            Issue.record("a name outside the vocabulary was answered rather than refused")
        } catch let refusal as Capabilities.Refused {
            guard case let .unknownBackend(_, configured) = refusal else {
                Issue.record("an unfiltered typo was refused as something other than unknown")
                return
            }
            #expect(configured == Self.everyConfiguredRow, """
                a project that selected no profiles was offered a narrower set of alternatives \
                than it is entitled to: \(configured)
                """)
        }
    }

    // MARK: capabilities · work that must not happen

    @Test func `capabilities neither contacts nor unlocks an endpoint the profile masks`()
        async throws
    {
        // "Applied BEFORE enumeration" is a claim about work that does not
        // happen. A masked endpoint dropped from the rendering AFTER its probe
        // would still have had cowork open a connection to a host on this
        // project's behalf and go looking for a key on its behalf — neither of
        // which this project is entitled to cause.
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        _ = try await capabilities(configuration, watching: watcher)
            .rendered(credentials: watcher)

        #expect(watcher.contactedHosts == ["127.0.0.1:51101"], """
            an endpoint this project's profile does not name was contacted. Filtering applied \
            after the probe is not filtering applied before enumeration: \(watcher.contactedHosts)
            """)
        #expect(watcher.unlockedReferences == ["COWORK_FAKE_BEACON_KEY"], """
            a credential belonging to a masked endpoint was resolved for a project that may not \
            name that endpoint at all: \(watcher.unlockedReferences)
            """)
    }

//: @use-case:end capabilities.a_masked_backend_is_neither_enumerated_nor_offered
//: @use-case:catalogue.a_masked_backend_is_neither_listed_nor_offered

    // MARK: catalogue · listing

    @Test(arguments: everyRow)
    func `catalogue lists a configured row exactly when the profile makes it visible`(
        backend: String, visible: Bool
    ) async throws {
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        let answer = try await catalogue(configuration, watching: watcher)
            .rendered(credentials: watcher)
        let rows = enumerated(in: answer)

        #expect(rows.contains(backend) == visible, visible ? """
            `\(backend)` is named by this project's profile and `catalogue` left it out: \(rows)
            """ : """
            `catalogue` listed `\(backend)`, which this project's profile does not name. Clause 10 \
            is about enumeration, and `catalogue` enumerates: \(rows)
            """)
    }

    @Test func `catalogue lists every configured row for a project that selects no profiles`()
        async throws
    {
        let configuration = try configured()
        let watcher = Watcher()

        let answer = try await catalogue(configuration, watching: watcher)
            .rendered(credentials: watcher)

        #expect(enumerated(in: answer).sorted() == Self.everyConfiguredRow, """
            a project that selected no profiles lost rows it is entitled to see: \
            \(enumerated(in: answer).sorted())
            """)
    }

    @Test(arguments: everyRow)
    func `catalogue answers for a visible row and refuses a masked one as masked`(
        backend: String, visible: Bool
    ) async throws {
        let configuration = try narrowed
        let watcher = Watcher()

        do {
            let answer = try await catalogue(configuration, watching: watcher)
                .rendered(narrowedTo: backend, credentials: watcher)
            #expect(visible, """
                `catalogue` answered for `\(backend)`, which this project's profile does not name. \
                A models listing is exactly the fact a masked project should not be able to read: \
                \(answer.prefix(400))
                """)
            #expect(enumerated(in: answer) == [backend], "\(enumerated(in: answer))")
        } catch let refusal as Catalogue.Refused {
            #expect(!visible, """
                `catalogue` refused `\(backend)`, and this project's profile names it: \
                \(refusal.text)
                """)
            if case .unknownBackend = refusal {
                Issue.record("""
                    a masked `\(backend)` was refused as an UNKNOWN name, which sends the caller \
                    hunting for a typo in a name they spelled correctly: \(refusal.text)
                    """)
            }
            #expect(refusal.text.contains(backend), "\(refusal.text)")
            for other in Self.maskedRows where other != backend {
                #expect(!refusal.text.contains(other), """
                    the refusal handed over `\(other)`, another name this project may not use: \
                    \(refusal.text)
                    """)
            }
        }
    }

    @Test func `catalogue offers only visible rows as alternatives for a name nobody configured`()
        async throws
    {
        let configuration = try narrowed
        let watcher = Watcher()

        do {
            _ = try await catalogue(configuration, watching: watcher)
                .rendered(narrowedTo: Self.typo, credentials: watcher)
            Issue.record("a name outside the vocabulary was listed rather than refused")
        } catch let refusal as Catalogue.Refused {
            guard case let .unknownBackend(named, configured) = refusal else {
                Issue.record("a name nobody configured was refused as something else: \(refusal.text)")
                return
            }
            #expect(named == Self.typo)
            #expect(configured == Self.visibleRows, """
                `catalogue` offered a mistyping caller the names of backends this project may not \
                use: \(configured)
                """)
        }
    }

    @Test func `catalogue never asks an endpoint the profile masks for its listing`() async throws {
        // Heavier than the capabilities probe and for the same reason: this one
        // reads a whole listing back. A masked provider asked and then dropped
        // would have had cowork send this project's credential to a host the
        // project may not name.
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let watcher = Watcher()

        _ = try await catalogue(configuration, watching: watcher)
            .rendered(credentials: watcher)

        #expect(watcher.contactedHosts == ["127.0.0.1:51101"], """
            `catalogue` asked an endpoint this project's profile does not name: \
            \(watcher.contactedHosts)
            """)
        #expect(watcher.unlockedReferences == ["COWORK_FAKE_BEACON_KEY"], """
            `catalogue` resolved the credential of a masked endpoint: \(watcher.unlockedReferences)
            """)
    }

//: @use-case:end catalogue.a_masked_backend_is_neither_listed_nor_offered
//: @use-case:hands.a_masked_backend_is_refused_rather_than_probed

    // MARK: hands

    @Test(arguments: everyRow)
    func `hands answers for a visible row and refuses a masked one as masked`(
        backend: String, visible: Bool
    ) async throws {
        // `hands` never enumerates — `backend` is required — so clause 10 lands
        // on it entirely as the refusal and its alternatives. It is also the one
        // tool whose unmasked answer is a false STATEMENT rather than a leak:
        // see the note on the suite.
        let configuration = try narrowed
        try requireEveryShape(configuration)
        let stage = hands(configuration)

        do {
            let answer = try await stage.hands.rendered(for: backend)
            #expect(visible, """
                `hands` answered for `\(backend)`, which this project's profile does not name: \
                \(answer.prefix(400))
                """)
            #expect(enumerated(in: answer) == [backend], "\(enumerated(in: answer))")
            if !visible {
                // THE LIE, named. `not_proven` means "it ran, and no such file
                // came back" — never "cannot" and never "absent". Said about a
                // row this project merely may not use, it tells a caller the
                // backend is broken and sends them to fix a worker that is
                // working perfectly well for everybody else.
                #expect(field("hands", in: answer) != "not_proven", """
                    `hands` reported `not_proven` for `\(backend)`, which this project may not \
                    name. Nothing was dispatched — `Dispatcher` masked it — so the attempt line \
                    describes a run that never happened, and the row reads as a broken backend \
                    rather than as a decision somebody made about this project: \
                    \(answer.prefix(400))
                    """)
            }
            if backend == "kept" {
                // The guard that keeps the assertions above from being vacuous.
                // `kept` is the one row in this fixture `hands` really does
                // dispatch for, so "a masked row starts none" only means
                // something while a visible one starts one.
                #expect(stage.dispatchesStarted == 1, """
                    `hands` answered for a visible accepted CLI row without starting a dispatch at \
                    all, so "a masked row starts none" is a claim about nothing
                    """)
            }
        } catch let refusal as Hands.Refused {
            #expect(!visible, """
                `hands` refused `\(backend)`, and this project's profile names it: \
                \(refusal.message)
                """)
            #expect(stage.dispatchesStarted == 0, """
                a dispatch was started for `\(backend)` before the refusal. A masked row must be \
                refused BEFORE a worker is asked for, not after
                """)
            if case .unknownBackend = refusal {
                Issue.record("""
                    a masked `\(backend)` was refused as an UNKNOWN name: \(refusal.message)
                    """)
            }
            #expect(refusal.message.contains(backend), "\(refusal.message)")
            for other in Self.maskedRows where other != backend {
                #expect(!refusal.message.contains(other), """
                    the refusal handed over `\(other)`, another name this project may not use: \
                    \(refusal.message)
                    """)
            }
        }

        // Outside the branches, because it is true of a masked row however the
        // call came back. This is the claim that makes `hands` different from
        // the other two tools: an unmasked answer here is not a description of a
        // backend, it is a WORKER started for a project that may not dispatch to
        // it at all.
        if !visible {
            #expect(stage.dispatchesStarted == 0, """
                `hands` started \(stage.dispatchesStarted) dispatch(es) on behalf of a project \
                whose profile does not name `\(backend)`
                """)
        }
    }

    @Test func `hands offers only visible rows as alternatives for a name nobody configured`()
        async throws
    {
        let configuration = try narrowed
        try requireEveryShape(configuration)

        do {
            _ = try await hands(configuration).hands.rendered(for: Self.typo)
            Issue.record("a name outside the vocabulary was probed rather than refused")
        } catch let refusal as Hands.Refused {
            guard case let .unknownBackend(named, configured) = refusal else {
                Issue.record("a name nobody configured was refused as something else")
                return
            }
            #expect(named == Self.typo)
            #expect(configured == Self.visibleRows, """
                `hands` offered a mistyping caller the names of backends this project may not \
                use: \(configured)
                """)
        }
    }

    @Test func `hands offers every configured row as an alternative when no profile is selected`()
        async throws
    {
        let configuration = try configured()

        do {
            _ = try await hands(configuration).hands.rendered(for: Self.typo)
            Issue.record("a name outside the vocabulary was probed rather than refused")
        } catch let refusal as Hands.Refused {
            guard case let .unknownBackend(_, configured) = refusal else {
                Issue.record("an unfiltered typo was refused as something other than unknown")
                return
            }
            #expect(configured == Self.everyConfiguredRow, """
                a project that selected no profiles was offered a narrower set of alternatives \
                than it is entitled to: \(configured)
                """)
        }
    }
}

//: @use-case:end hands.a_masked_backend_is_refused_rather_than_probed
