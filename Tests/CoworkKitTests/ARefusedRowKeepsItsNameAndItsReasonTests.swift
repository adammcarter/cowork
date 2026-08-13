//: @use-case:dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
@testable import CoworkKit
import Foundation
import Testing

/// **A row this build cannot run keeps its NAME and its REASON.**
///
/// The reader refuses a row rather than the file, and `unrunnableBackends` is
/// where the refused name goes on living. Leaving the name out entirely would
/// have a dispatch to it answer "no such backend" while the row sits in the
/// user's own file, and `hands` would report it as unknown rather than
/// `not_attempted`.
///
/// ```
///   [cli.grok] the reader would not stand behind
///        │
///        ├─ name kept, reason kept  -> capabilities: rejected(<the reader's words>)
///        ├─ name kept, reason lost  -> rejected(), and nobody can act on it
///        └─ name dropped            -> "no such backend", for a row in the file
/// ```
///
/// `ConfigurationTests` could not see any of that. Its one assertion about this
/// map is `unrunnableBackends["stream-worker"] == nil` — satisfied by the map
/// being EMPTY — and every row of the real example file resolves, so the map is
/// empty there too. Nothing in it asserted a name was PRESENT, which is the
/// whole of the rule. Measured: dropping the reason at the assignment left that
/// suite green.
///
/// `AnUnrunnableRowIsNotATypoTests` proves the neighbouring claim from the
/// PROFILE side — that a profile naming a refused row is valid configuration.
/// This is the reader's own half: the name and the words that came with it,
/// read back where a caller actually meets them.
@Suite
struct ARefusedRowKeepsItsNameAndItsReasonTests {

    /// A relative spelling with a slash: refused by `ExecutableResolution` on
    /// every machine, with no dependence on what happens to sit on this one's
    /// search path. An absolute pathname would NOT do — an absolute image that
    /// is absent at load is admitted deliberately, as a preflight fact.
    private static let refusedSpelling = "tools/grok"

    /// One file holding all three shapes at once, so no assertion below can be
    /// a property of a file that contains only one of them: a row the reader
    /// refuses, a SECOND row it refuses for a different reason, and a row it
    /// admits.
    private static var file: String {
        """
        [cli.grok]
        executable = "\(refusedSpelling)"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [cli.stray]
        executable = ""
        args = ["run", "{task}"]
        task_delivery = "argv"

        [cli.opencode]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """
    }

    private func snapshot() throws -> Configuration {
        do {
            return try Configuration.read(source: Self.file)
        } catch {
            Issue.record("""
                the configuration under test did not load at all, so there was no snapshot to \
                read a refused row out of: \(error)
                """)
            throw error
        }
    }

    // MARK: The reader's own map

    @Test func `a row the reader refused is in the configuration by name`() throws {
        let file = try snapshot()

        // The premise: these really are rows the reader would not stand behind,
        // and one it would. Without it everything below could be true of a file
        // where nothing was refused.
        #expect(file.backends.keys.sorted() == ["opencode"], """
            the fixture stopped discriminating: \(file.backends.keys.sorted()) survived admission
            """)

        #expect(file.unrunnableBackends.keys.sorted() == ["grok", "stray"], """
            a row the reader refused is not in the configuration at all — so a dispatch to it is \
            answered `no such backend` for a row sitting in the user's own file, and `hands` \
            reports it as unknown rather than not_attempted: \(file.unrunnableBackends)
            """)
        // The other side of the same claim, and the one an assertion satisfied
        // by emptiness cannot make: a row that DOES resolve is not in here.
        #expect(file.unrunnableBackends["opencode"] == nil, """
            a runnable row was filed as unrunnable, which is the rule above wearing the mask of \
            a build that refuses everything: \(file.unrunnableBackends)
            """)
    }

    @Test func `the reason kept is the one that row was refused for`() throws {
        let file = try snapshot()

        let grok = try #require(file.unrunnableBackends["grok"], """
            the refused row kept no reason at all, so nothing downstream can say why it cannot \
            run: \(file.unrunnableBackends)
            """)
        let stray = try #require(file.unrunnableBackends["stray"], """
            the second refused row kept no reason at all: \(file.unrunnableBackends)
            """)

        #expect(grok.contains(Self.refusedSpelling), """
            the reason does not name what the user actually wrote, so it cannot send them to the \
            line they wrote it on: \(grok)
            """)
        #expect(grok != stray, """
            two rows refused for two different reasons carry the SAME words, so the reason is a \
            constant rather than this row's own and answers nobody's question: \(grok)
            """)
    }

    // MARK: What a caller is told when they ask

    /// The rows of one `capabilities` answer, keyed by the identifier each is
    /// about.
    private func rows(of configuration: Configuration,
                      narrowedTo name: String? = nil) async throws -> [String: String] {
        let rendered = try await Capabilities(configuration: configuration) { _, _ in
            Issue.record("a configuration with no endpoint in it consulted the probe seam")
            return EndpointRelay.Received(status: nil, body: Data(),
                                          oversize: false, faultCode: nil)
        }.rendered(narrowedTo: name, credentials: EnvironmentCredentials(environment: [:]))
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

    @Test func `capabilities answers about the refused row rather than denying it exists`()
        async throws
    {
        // The surface the name and the reason exist FOR. `capabilities` is what
        // a caller asks before dispatching, and a row the reader dropped is
        // indistinguishable there from a name nobody ever configured.
        let rows = try await rows(of: try snapshot())

        let grok = try #require(rows["grok"], """
            `capabilities` has no row at all for a backend that is in the user's file, so the \
            one place a caller could have found out why it cannot run says nothing: \
            \(rows.keys.sorted())
            """)
        #expect(value("configuration-admission", in: grok) == "rejected",
                "the fixture stopped being a rejected row: \(grok)")
        let reported = try #require(value("configuration-rejection-display", in: grok), """
            the rejected row carries no rejection line, so a caller is told the row is refused \
            and never told what to change: \(grok)
            """)
        #expect(reported.contains(Self.refusedSpelling), """
            the rejection reported to the caller does not carry the reader's own words about \
            what the row named: \(reported)
            """)
        // And the discrimination, so none of the above is satisfied by a build
        // that reports every row as rejected.
        let opencode = try #require(rows["opencode"], "no row for the runnable backend: \(rows)")
        #expect(value("configuration-admission", in: opencode) == "accepted", """
            a row the reader admitted was reported as rejected: \(opencode)
            """)
    }

    @Test func `a name that is nowhere in the file is still refused as unknown`() async throws {
        // THE CONTROL. Keeping a refused row's name must not be achieved by
        // answering about every name — `grok-the-typo` appears in no `[cli.*]`
        // heading, and asking about it has to be refused where the caller wrote
        // it.
        let file = try snapshot()

        let failure = await #expect(throws: Capabilities.Refused.self) {
            _ = try await self.rows(of: file, narrowedTo: "grok-the-typo")
        }
        let refusal = try #require(failure, """
            a backend nobody configured was answered about, so the refused row above keeps its \
            name only because every name is kept
            """)
        guard case let .unknownBackend(named, configured) = refusal else {
            Issue.record("refused for something other than an unknown name: \(refusal)")
            return
        }
        #expect(named == "grok-the-typo")
        #expect(configured == ["grok", "opencode", "stray"], """
            the refusal does not offer the vocabulary the file actually holds, and a refused row \
            belongs in it: \(configured)
            """)
    }

    @Test func `capabilities answers about the refused row when asked for it alone`() async throws {
        // Narrowed, which is how a caller who already knows the name asks. This
        // is the call that THROWS when the name was dropped, rather than merely
        // coming back a row short.
        let rows = try await rows(of: try snapshot(), narrowedTo: "grok")

        #expect(rows.keys.sorted() == ["grok"], """
            asking `capabilities` about a refused row by name did not answer about that row: \
            \(rows.keys.sorted())
            """)
    }
}
//: @use-case:end dispatch.configuration.nothing_in_the_file_is_quietly_passed_over
