//: @use-case:dispatch.model.capabilities_says_whether_a_row_takes_a_dispatch_time_model
@testable import CoworkKit
import Foundation
import Testing

/// `capabilities` says of every row whether it takes a dispatch-time model, so a
/// caller can tell `zen` from `zen/<model>` without reading the user's TOML.
///
/// Without it the two refusals this slice adds are both discoverable only by
/// tripping over them: an agent that names `zen` is refused for wanting a model,
/// an agent that names `zen/x` against a plain row is refused for supplying one,
/// and nothing anywhere told it which shape this row wanted. `capabilities`
/// exists to be asked BEFORE dispatching, and every other declared fact about a
/// row — `interactive`, `resume`, `standing` — is already on it in the same
/// `key: value` grammar.
///
/// ```
///   model: accepted        the row declares `model_args`; a caller MAY name a
///                          model, and the harness chooses when nobody does
///   model: not_declared    the row declares none; `row/model` against it is
///                          refused, so naming one is a mistake
/// ```
///
/// **The spelling is RED's and the design does not fix it**, exactly as the
/// `follow_up` refusal names were RED's: this repository refuses and declares BY
/// NAME everywhere, and a caller that has to parse English is a caller ADR 016
/// clause 4 refuses. What the design DOES fix is that every row answers, so an
/// absent line is never something a caller has to interpret.
///
/// Two words rather than a boolean, and on the same rule `standing` keeps: the
/// value says what a caller must DO, and `true`/`false` would leave "does it
/// take one, or does it need one?" to be guessed.
@Suite
struct ACapabilityRowSaysWhetherARowTakesAModelTests {

    /// The key a caller branches on.
    private static let key = "model"
    /// The row takes a dispatch-time model, and refuses a bare dispatch.
    private static let accepted = "accepted"
    /// The row takes none, and refuses one that is offered.
    private static let notDeclared = "not_declared"

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so there was no snapshot to look at: \
                \(error)
                """)
            throw error
        }
    }

    /// One snapshot holding all four shapes a row can have: model-aware,
    /// plain, one the reader refused, and an endpoint.
    ///
    /// `/no/such/image/anywhere` is refused by `ExecutableResolution` and stays
    /// in the snapshot as a REJECTED row — which is where a caller finds out why
    /// they cannot use it, and is the one row whose declarations this build will
    /// not act on whatever they said.
    private var snapshot: Configuration {
        get throws {
            try configured("""
            [cli.zen]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "opencode/{model}"]

            [cli.helper]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"

            [cli.broken]
            executable = "no-such-image-anywhere-on-this-machine"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "{model}"]

            [provider.elsewhere]
            base_url = "http://127.0.0.1:1/v1"
            kind = "anthropic"
            """)
        }
    }

    /// The rows of one answer, keyed by the identifier each is about.
    private func rows(of configuration: Configuration) async throws -> [String: String] {
        let rendered = try await Capabilities(configuration: configuration) { _, _ in
            Issue.record("a structurally not-probed row consulted the probe seam")
            return EndpointRelay.Received(status: nil, body: Data(),
                                          oversize: false, faultCode: nil)
        }.rendered(credentials: EnvironmentCredentials(environment: [:]))
        var rows: [String: String] = [:]
        for block in rendered.components(separatedBy: "\n\n") {
            for line in block.split(separator: "\n", omittingEmptySubsequences: false)
                where line.hasPrefix("backend-id: ") {
                rows[String(line.dropFirst("backend-id: ".count))] = block
            }
        }
        return rows
    }

    private func value(_ key: String, in row: String) -> String? {
        for line in row.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let colon = line.firstIndex(of: ":"),
                  line[line.startIndex..<colon] == Substring(key) else { continue }
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            return value
        }
        return nil
    }

    // MARK: What each shape of row says

    /// It said `required` until 2026-09-03, when a bare dispatch to such a row
    /// stopped being refused. The word had gone stale in the one way that
    /// matters: a caller reading it would believe they had to name a model they
    /// may not have, which is what kept rows pinned to a single one.
    @Test func `a row declaring a model mechanism says a model is accepted`() async throws {
        let rows = try await rows(of: try snapshot)
        let zen = try #require(rows["zen"], "no row for the model-aware backend: \(rows.keys)")

        #expect(value(Self.key, in: zen) == Self.accepted, """
            an agent reading this row cannot tell that `zen/<model>` is available to it, nor \
            that `zen` alone is fine — and a row reported as demanding something it does not \
            is worse than one saying nothing: \(zen)
            """)
    }

    @Test func `a row declaring none says so rather than leaving the caller to find out`()
        async throws
    {
        let rows = try await rows(of: try snapshot)
        let helper = try #require(rows["helper"], "no row for the plain backend: \(rows.keys)")

        #expect(value(Self.key, in: helper) == Self.notDeclared, """
            an agent reading this row cannot tell that `helper/anything` will be refused. Saying \
            nothing is the answer that has to be interpreted, and this tool exists so nothing \
            here has to be: \(helper)
            """)
    }

    @Test func `a row the reader refused declares nothing this build will act on`() async throws {
        // The same rule the session fields already keep: a row the reader would
        // not stand behind never became a descriptor, so whatever its
        // `model_args` said is not something this build is going to do. Reporting
        // `required` here would send a caller to name a model for a backend that
        // cannot run at all.
        let rows = try await rows(of: try snapshot)
        let broken = try #require(rows["broken"], "no row for the rejected backend: \(rows.keys)")

        #expect(value("configuration-admission", in: broken) == "rejected",
                "the fixture stopped being a rejected row: \(broken)")
        #expect(value(Self.key, in: broken) == Self.notDeclared, """
            a row the configuration reader refused is advertising a model mechanism it never \
            built a descriptor for: \(broken)
            """)
    }

    @Test func `every row answers, so an absent line is never an answer`() async throws {
        // The reason `interactive` and `resume` are on every row including
        // endpoints: a field present on some rows and absent on others makes
        // absence a value, and a caller then has to know which rows are allowed
        // to omit it.
        let rows = try await rows(of: try snapshot)

        #expect(rows.count == 4, "the snapshot lost a row: \(rows.keys.sorted())")
        for (name, row) in rows {
            #expect(value(Self.key, in: row) != nil, """
                the row for `\(name)` says nothing about whether it takes a dispatch-time model, \
                so a caller has to infer it from the row's absence of a line: \(row)
                """)
        }
    }

    // MARK: The snapshot revision follows the declaration

    @Test func `the snapshot revision changes when a row gains or loses its model mechanism`()
        async throws
    {
        // A revision is what makes the facts in one answer checkable against
        // each other, and it already covers the selected session driver for
        // exactly this reason: a file that changed which CONTRACT a row speaks
        // is a different snapshot, and a revision that said otherwise would let
        // two servers holding different contracts claim the same word. Taking a
        // model at dispatch time is that kind of change.
        let plain = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """)
        let modelAware = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        """)

        let credentials = EnvironmentCredentials(environment: [:])
        let before = try await Capabilities(configuration: plain)
            .rendered(credentials: credentials)
        let after = try await Capabilities(configuration: modelAware)
            .rendered(credentials: credentials)

        #expect(value("configuration-snapshot-revision", in: before)
            != value("configuration-snapshot-revision", in: after), """
            two configurations that mean different things to a dispatch produced the same \
            revision word, so nothing can tell them apart: \(before)
            """)
    }
}

//: @use-case:end dispatch.model.capabilities_says_whether_a_row_takes_a_dispatch_time_model
