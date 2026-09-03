import Foundation
import Testing

/// The journey for
/// `dispatch.profiles.the_running_server_actually_applies_the_projects_selection`.
///
/// **Measured on 2026-08-13, against the shipped binary rather than inferred.**
/// A global file declaring `[cli.alpha]`, `[cli.secret]` and `[profile.safe]
/// cli = ["alpha"]`; a project `cowork.toml` saying `profiles = ["safe"]`; the
/// server started with its working directory set to that project:
///
/// ```
///   capabilities   enumerated BOTH alpha and secret
///   hands secret   RAN IT — twice (hands-attempts: 2)
///   dispatch       ACCEPTED, ran to succeeded, and `output` returned base64
///                  decoding to exactly the canary task text
/// ```
///
/// The masked backend's own stdout carried the task. Every profile-masking
/// filter in the build is a no-op in the real product, because
/// `Configuration.selection` is `.absent` in every shipped process:
/// `Configuration.selection(in:)` has zero callers under `Sources/`, and
/// `Configuration.read` never passes `selection:`, which defaults to `.absent`
/// at `Configuration.swift:198`.
///
/// **So this suite exists because the unit suites cannot see it.** Seventy-one
/// profile tests pass while the product does none of this; every one of them
/// hands the snapshot a selection the product never produces. These four
/// journeys drive the real binary over the same stdio a real client uses, from
/// inside a real project directory, and read what a real caller would be told.
///
/// The three enumerating tools are asked in ONE session on purpose: "every tool
/// answers through the same selection" is a claim about one process, and three
/// sessions could not catch two tools disagreeing.
@Suite
struct TheServerAppliesTheProjectsOwnSelectionJourney {
    private let stage: JourneyStage
    /// The path a masked worker would write if it ever ran. It holds the TASK
    /// TEXT, so a failure shows what actually reached the backend rather than
    /// only that something did.
    private let ranMarker: String
    /// The canary the whole suite is written around: it must never reach a
    /// backend the project's own file masked away.
    private static let canaryTask = "CANARY-TASK-TEXT-MUST-NOT-REACH-A-MASKED-BACKEND"
    /// The repository-wide canary. Checked before and after, because a journey
    /// that leaves it behind has escaped its own stage.
    private let repositoryCanary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
        ranMarker = stage.path("the-masked-worker-ran")
    }

    /// A global configuration with two rows and a profile naming exactly one of
    /// them — the arrangement in which "what this project may see" has an answer
    /// that is neither everything nor nothing.
    private func globallyConfigured() throws -> [String: String] {
        let alpha = try stage.script("alpha", "printf 'the permitted worker ran'\n")
        // It records the TASK it was handed. A marker that only said "I ran"
        // would prove the spawn and not the disclosure, and the disclosure is
        // what the measured defect actually cost.
        let secret = try stage.script("secret", """
        printf '%s' "$1" > \(ranMarker)
        printf 'the masked worker ran'

        """)
        return try stage.configured(
            stage.backend("alpha", running: alpha)
                + stage.backend("secret", running: secret)
                + """
                [profile.safe]
                cli = ["alpha"]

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

    private var maskedWorkerRan: Bool {
        FileManager.default.fileExists(atPath: ranMarker)
    }

    /// What the masked worker was handed, for a failure to quote.
    private var whatReachedTheMaskedWorker: String {
        (try? String(contentsOfFile: ranMarker, encoding: .utf8)) ?? "<nothing>"
    }

    private func requireNoStrayCanary(_ when: String) {
        #expect(!FileManager.default.fileExists(atPath: repositoryCanary),
                "\(repositoryCanary) exists \(when) this journey, so something wrote outside its stage")
    }

    //: @use-case:dispatch.profiles.the_running_server_actually_applies_the_projects_selection
    // MARK: A9 — one process, three tools, one answer

    @Test func `every enumerating tool the running server offers omits the masked backend`()
        throws
    {
        requireNoStrayCanary("before")
        let environment = try globallyConfigured()
        let project = try projectDirectory("selecting", selecting: #"profiles = ["safe"]"#)

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in .call(id: 3, "backend_models", [:]) },
            { _ in .call(id: 4, "backend_prove", ["backend": "secret"]) },
            { _ in .call(id: 5, "backend_prove", ["backend": "alpha"]) },
        ], environment: environment)

        let capabilities = CapabilityAnswer(try #require(outcome.replies[2],
                                                         "capabilities answered nothing at all"))
        #expect(capabilities.backends == ["alpha"], """
            the running server enumerated \(capabilities.backends) for a project whose own \
            cowork.toml selects `safe`, which names `alpha` and nothing else. A backend the \
            project was never granted is named back to it as available: \
            \(capabilities.raw.prefix(800))
            """)

        let catalogue = CatalogueAnswer(try #require(outcome.replies[3],
                                                     "catalogue answered nothing at all"))
        #expect(catalogue.backends == ["alpha"], """
            catalogue listed \(catalogue.backends) under the same selection, in the same process. \
            Two tools of one server disagreeing about what a project may see is worse than \
            either being wrong alone: \(catalogue.raw.prefix(800))
            """)

        let masked = try #require(outcome.replies[4], "hands answered nothing at all")
        #expect(masked.isError, """
            hands answered about `secret` for a project that cannot see it: \(masked.text)
            """)
        #expect(masked.text.contains("maskedBackend"), """
            hands refused, but not as a masking decision, which sends the caller to the wrong \
            file: \(masked.text)
            """)
        #expect(!maskedWorkerRan, """
            and hands RAN the masked backend — it is a tool that dispatches, so a refusal that \
            arrives after the probe is no refusal at all. What reached it: \
            \(whatReachedTheMaskedWorker)
            """)

        // THE CONTROL. Without it every assertion above is satisfied by a
        // server that shows nothing and probes nothing.
        let permitted = try #require(outcome.replies[5], "hands answered nothing about alpha")
        #expect(!permitted.text.contains("maskedBackend"), """
            the backend the project's own profile names was masked away too, so the selection is \
            not narrowing anything — it is refusing everything: \(permitted.text)
            """)
        requireNoStrayCanary("after")
    }

    // MARK: A10 — a masked dispatch is refused, and nothing runs

    @Test func `a dispatch to the masked backend is refused and its worker never runs`() throws {
        requireNoStrayCanary("before")
        let environment = try globallyConfigured()
        let project = try projectDirectory("selecting", selecting: #"profiles = ["safe"]"#)

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": Self.canaryTask, "backend": "secret",
                                             "workspace": NSNull()]) },
            // Whatever the dispatch answered, give the run every chance to
            // happen before anything is concluded from an absent marker. A
            // refusal answers immediately and this waits on an identifier that
            // does not exist; an ADMITTED dispatch is waited out properly, so
            // "the worker never ran" is never a statement about timing.
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
            // THE CONTROL, in the SAME process: the backend the profile does
            // name must still run, or masking is indistinguishable from a
            // server that refuses everything.
            { _ in .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": "summarise the release notes",
                                             "backend": "alpha", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[4]),
                                               "timeout_seconds": 20]) },
        ], environment: environment)

        let refusal = try #require(outcome.replies[2], "dispatch answered nothing at all")
        #expect(refusal.isError, """
            the running server ACCEPTED a dispatch to a backend this project's own file masks \
            away, and answered \(refusal.text)
            """)
        #expect(refusal.text.contains("not available to this project"), """
            it refused, but not as a profile decision: \(refusal.text)
            """)
        #expect(!maskedWorkerRan, """
            the masked worker RAN. A spawn is a disclosure no later refusal takes back, and what \
            it was handed was: \(whatReachedTheMaskedWorker)
            """)

        let permitted = try #require(outcome.replies[5], "the permitted dispatch was never waited on")
        #expect(permitted.text.contains("state: succeeded"), """
            the backend the project's profile NAMES could not run in the same process: \
            \(permitted.text)
            """)
        requireNoStrayCanary("after")
    }

    // MARK: A12 — no project file, nothing taken away

    /// **A CONTROL, and it is green before the behaviour is built**, because a
    /// server that reads no project file at all shows everything by accident.
    ///
    /// It stays because it is the only thing standing between this slice and a
    /// fix that narrows every project on the machine. A build that answered a
    /// missing file with an empty selection would pass every other test here and
    /// leave every user without a `cowork.toml` unable to reach anything.
    @Test func `a project directory with no file of its own still sees every backend`() throws {
        requireNoStrayCanary("before")
        let environment = try globallyConfigured()
        let project = try projectDirectory("bare", selecting: nil)

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: environment)

        let capabilities = CapabilityAnswer(try #require(outcome.replies[2],
                                                         "capabilities answered nothing at all"))
        #expect(capabilities.backends == ["alpha", "secret"], """
            a project directory holding no cowork.toml was narrowed to \(capabilities.backends). \
            No file is not an empty selection: it means every backend the user authorised
            """)
        requireNoStrayCanary("after")
    }

    // MARK: A13 — a project file this build cannot read stops the server

    @Test func `a project file carrying a key this build does not read stops the server by name`()
        throws
    {
        requireNoStrayCanary("before")
        let environment = try globallyConfigured()
        let project = try projectDirectory("unknown-key", selecting: "roles = []")

        let outcome = try conversing(in: project, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 78, """
            the server did not refuse service over a project file carrying `roles`. Its exit \
            status was \(String(describing: outcome.exitStatus)) — a key this build does not read \
            took effect as silence, and silence in a project file means every backend the user \
            has. Configuration refusals exit 78 (EX_CONFIG) before a single tool is served
            """)
        #expect(outcome.standardError.contains("roles"), """
            nothing on standard error names the key that stopped it, so an operator has a server \
            that will not start and no line to look at: \(outcome.standardError)
            """)
        #expect(outcome.replies[2] == nil, """
            it served `capabilities` anyway. A refusal that answers tools first is not a refusal: \
            \(String(describing: outcome.replies[2]?.text))
            """)
        requireNoStrayCanary("after")
    }

    //: @use-case:end dispatch.profiles.the_running_server_actually_applies_the_projects_selection

    // MARK: The location rule, where it can actually be broken

    /// **A unit test on the reader cannot hold this on its own.**
    ///
    /// `AProjectFileIsReadFromExactlyOnePlaceTests` proves the reader does not
    /// climb, and the reader is only half the rule: a composition root that
    /// walked up the tree itself and handed the reader whichever directory it
    /// found a file in would leave that suite perfectly green while the product
    /// searched parents. The rule lives in the pair, so it is asserted on the
    /// pair — one binary, started in a child directory, twice.
    //: @use-case:dispatch.profiles.a_project_file_is_read_from_exactly_one_place
    @Test func `reads the file where the server was started and never one in the directory above`()
        throws
    {
        requireNoStrayCanary("before")
        let environment = try globallyConfigured()
        let outer = try projectDirectory("outer", selecting: #"profiles = ["safe"]"#)
        let inner = try projectDirectory("outer/inner", selecting: nil)

        let inherited = try conversing(in: inner, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: environment)
        let fromTheParent = CapabilityAnswer(try #require(inherited.replies[2],
                                                          "capabilities answered nothing at all"))
        #expect(fromTheParent.backends == ["alpha", "secret"], """
            a server started in \(inner) was narrowed to \(fromTheParent.backends) by the \
            cowork.toml in \(outer). A checkout inside another repository would silently inherit \
            a narrowing nobody wrote for it, and widen again the day that outer file is deleted
            """)

        // THE OTHER HALF, and without it the arm above is satisfied by a
        // product that reads no project file anywhere — which is exactly the
        // build this slice starts from.
        try #"profiles = ["safe"]"#.write(
            to: URL(fileURLWithPath: inner).appendingPathComponent("cowork.toml"),
            atomically: true, encoding: .utf8)
        let own = try conversing(in: inner, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: environment)
        let fromItself = CapabilityAnswer(try #require(own.replies[2],
                                                       "capabilities answered nothing at all"))
        #expect(fromItself.backends == ["alpha"], """
            the same directory's OWN cowork.toml did not narrow it either — it enumerated \
            \(fromItself.backends). The server reads no project file at all, so "the parent is \
            not read" above proves nothing
            """)
        requireNoStrayCanary("after")
    }

}
