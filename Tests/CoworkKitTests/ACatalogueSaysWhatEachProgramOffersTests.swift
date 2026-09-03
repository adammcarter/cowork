@testable import CoworkKit
import Foundation
import Testing

/// `catalogue` asks CLI rows too, and says which kind of answer it got.
///
/// The tool's doc comment used to promise that `not_queried` meant "cowork did
/// not ask" and never "the program has nothing to offer" — and cowork asked no
/// CLI row anything, so a caller choosing a backend id and an effort had two
/// free strings and nothing telling them which strings exist. This suite is
/// about the answer that closes that, and about the line it draws inside it:
/// `model-id` is an exact identifier a caller may paste back into `dispatch`,
/// `printed-line` is a program's own sentence, and nothing renders one as the
/// other.
@Suite
final class ACatalogueSaysWhatEachProgramOffersTests {

    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-catalogue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// A fake program at a real path, run by the real spawn seam.
    private func program(_ body: String) throws -> String {
        let path = directory.appendingPathComponent("program-\(UUID().uuidString)")
        try ("#!/bin/sh\n" + body + "\n").write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: path.path)
        return path.path
    }

    /// One `[cli.<name>]` row, with a models table unless `models` is empty.
    private func row(_ name: String, running executable: String,
                     models: String, credential: String? = nil) -> String {
        """
        [cli.\(name)]
        executable = "\(executable)"
        args = ["-c", "{task}"]
        task_delivery = "argv"
        \(credential.map { "credential = \"\($0)\"" } ?? "")
        \(models)
        """
    }

    /// A minute, not ten seconds, and the number is about THIS MACHINE rather
    /// than about cowork: every test here spawns a real process, the suite runs
    /// them in parallel with a hundred and forty others, and a fixture that
    /// answers in milliseconds unloaded can take seconds under that. A test
    /// asserting what came back is not measuring the bound — the ones that ARE
    /// pass their own short value — so a generous default here removes a
    /// failure that would be reporting the machine's load as a defect.
    private func answer(_ toml: String, narrowedTo name: String? = nil,
                        environment: [String: String] = [:],
                        bytes: Int = ModelsBound.outputBytes,
                        within wait: Duration = .seconds(60)) async throws -> String {
        let configuration = try Configuration.read(source: toml)
        let catalogue = Catalogue(configuration: configuration,
                                  ask: { _, _ in
                                      // No endpoint here answers. Every provider
                                      // row in this suite exists to prove the
                                      // provider path is untouched, never to
                                      // exercise it.
                                      EndpointRelay.Received(status: nil, body: Data(),
                                                             oversize: false, faultCode: nil)
                                  },
                                  programBytes: bytes, programWait: wait)
        return try await catalogue.rendered(
            narrowedTo: name,
            credentials: EnvironmentCredentials(environment: environment))
    }

    /// The lines of one backend's row, so a claim about a row is made against
    /// the row rather than against the whole answer.
    private func rowLines(_ answer: String, _ backend: String) -> [String] {
        for block in answer.components(separatedBy: "\n\n")
        where block.hasPrefix("backend-id: \(backend)\n") || block == "backend-id: \(backend)" {
            return block.components(separatedBy: "\n")
        }
        return []
    }

    // MARK: A structured listing

    private static let listing = """
        {"data":[\
        {"id":"pine-5.6","isDefault":true,"defaultReasoningEffort":"low",\
        "supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"max"}]},\
        {"id":"pine-5.5"}]}
        """

    private func conversational(_ result: String = listing) throws -> String {
        try program("""
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":0,"result":{}}'
            IFS= read -r second || exit 6
            printf '%s\\n' '{"id":1,"result":\(result)}'
            """)
    }

    @Test func `a program's models and the efforts each one takes are listed`() async throws {
        let answer = try await answer(row("zen", running: try conversational(), models: """
            [cli.zen.models]
            source = "stdio_jsonrpc_model_list"
            args = []
            """))
        #expect(rowLines(answer, "zen") == [
            "backend-id: zen",
            "listing: catalogue",
            "model-count: 2",
            "default-model-id: pine-5.6",
            "model-id: pine-5.6",
            "model-default-effort: low",
            "model-effort: low",
            "model-effort: max",
            "model-id: pine-5.5",
        ], """
        an agent needs the model ids AND the efforts each one takes; a row that gave it one \
        of those leaves it inventing the other: \(answer)
        """)
    }

    @Test func `the model count equals the model-id lines beneath it`() async throws {
        let answer = try await answer(row("zen", running: try conversational(), models: """
            [cli.zen.models]
            source = "stdio_jsonrpc_model_list"
            args = []
            """))
        let lines = rowLines(answer, "zen")
        let declared = lines.first { $0.hasPrefix("model-count: ") }
            .map { $0.dropFirst("model-count: ".count) }
            .flatMap { Int($0) }
        #expect(declared == lines.filter { $0.hasPrefix("model-id: ") }.count, "\(lines)")
    }

    @Test func `an effort cowork cannot render exactly fails the whole backend`() async throws {
        // An identifier a caller cannot paste back is worse than none, and an
        // effort is a value they paste back exactly as an id is.
        let listing = #"{"data":[{"id":"pine-5","supportedReasoningEfforts":"#
            + #"[{"reasoningEffort":"lo\nmodel-id: forged"}]}]}"#
        let answer = try await answer(row("zen", running: try conversational(listing), models: """
            [cli.zen.models]
            source = "stdio_jsonrpc_model_list"
            args = []
            """))
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: unavailable",
                                            "listing-fault: identifier_not_renderable"], "\(answer)")
        #expect(!answer.contains("model-id: forged"), """
        an effort manufactured a line of its own: \(answer)
        """)
    }

    // MARK: A printed listing

    @Test func `a printed listing comes back as the program's own lines, said to be`() async throws {
        let answer = try await answer(row("zen", running: try program(
            "printf 'Available models:\\n  * pine-4.6 (default)\\n  - pine-4.5\\n'"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """))
        #expect(rowLines(answer, "zen") == [
            "backend-id: zen",
            "listing: transcribed",
            "printed-line-count: 3",
            "printed-line: Available models:",
            "printed-line:   * pine-4.6 (default)",
            "printed-line:   - pine-4.5",
        ], """
        a reader must never be guessing whether they hold an identifier or a sentence: \
        \(answer)
        """)
        #expect(!answer.contains("model-id:"), """
        cowork parsed a printed listing into identifiers it has no rule for: \(answer)
        """)
    }

    @Test func `a hostile scalar in a printed line is shown, not obeyed and not fatal`() async throws {
        // The `task-display` distinction: a transcript announces itself as the
        // program's own words, so an escape is rendered visibly rather than
        // costing the row every other line it had.
        let answer = try await answer(row("zen", running: try program(
            #"printf 'good line\nbad \033[31m line\nanother good one\n'"#), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """))
        let lines = rowLines(answer, "zen")
        #expect(lines.contains("printed-line-count: 3"), "\(lines)")
        #expect(lines.contains(#"printed-line: bad \u{1B}[31m line"#), "\(lines)")
        #expect(lines.contains("printed-line: another good one"), """
        one hostile scalar cost the row every line after it: \(lines)
        """)
    }

    @Test func `a printed line cannot forge a field`() async throws {
        let answer = try await answer(row("zen", running: try program(
            "printf 'listing: catalogue\\n'"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """))
        let lines = rowLines(answer, "zen")
        #expect(lines == ["backend-id: zen", "listing: transcribed", "printed-line-count: 1",
                          "printed-line: listing: catalogue"], """
        a program's own text arrived as a `listing:` line of its own: \(lines)
        """)
        // Two `listing:` lines exist in the block and only one of them is a
        // FIELD; a reader taking the first wins, which is why the forged one is
        // under a key that says what it is.
        #expect(lines.filter { $0 == "listing: catalogue" }.count == 0, "\(lines)")
    }

    // MARK: Rows nothing was asked of

    @Test func `a row declaring no source still says cowork did not ask`() async throws {
        let answer = try await answer(row("zen", running: "/bin/sh", models: ""))
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: not_queried"], "\(answer)")
    }

    @Test func `a row this build cannot run says the same, because there is no program`() async throws {
        let answer = try await answer("""
            [cli.zen]
            executable = "not/absolute"
            args = ["-c", "{task}"]
            task_delivery = "argv"
            """)
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: not_queried"], "\(answer)")
    }

    // MARK: Sources that stop

    @Test func `a source that fails names the stop, in cowork's own word`() async throws {
        let answer = try await answer(row("zen", running: try program("exit 7"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """))
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: unavailable",
                                            "listing-fault: command_failed",
                                            "listing-fault-value: exit:7"], "\(answer)")
    }

    @Test func `a program that hangs is cowork's own stop and not the tool's`() async throws {
        let clock = ContinuousClock()
        let started = clock.now
        let answer = try await answer(row("zen", running: try program("sleep 30"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """), within: .milliseconds(300))
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: unavailable",
                                            "listing-fault: timeout"], "\(answer)")
        #expect(clock.now < started.advanced(by: .seconds(10)))
    }

    @Test func `a program that says more than the bound loses its lines, not its truth`() async throws {
        let answer = try await answer(row("zen", running: try program(
            "for n in $(seq 1 400); do printf 'pine-%s\\n' $n; done"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """), bytes: 64)
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: unavailable",
                                            "listing-fault: response_too_large"], "\(answer)")
    }

    // MARK: The credential, and what never reaches the answer

    private static let fakeSecret = "NOT-A-REAL-KEY-8be1f0c2"

    @Test func `a row's credential reaches the program and appears nowhere in the answer`() async throws {
        let answer = try await answer(
            row("zen", running: try program(#"printf 'saw:%s\n' "${ZEN_TOKEN:-none}""#),
                models: """
                [cli.zen.models]
                source = "command_output"
                args = []
                """,
                credential: "env:ZEN_TOKEN"),
            environment: ["ZEN_TOKEN": Self.fakeSecret])
        // The program WAS handed it — the line below proves the credential
        // reached the child — which is what makes the absence a claim about
        // rendering rather than about a secret that never existed.
        #expect(rowLines(answer, "zen").contains("printed-line: saw:[cowork-redacted-credential]"),
                """
                either the credential never reached the program, or what came back is not \
                the marker: \(answer)
                """)
        #expect(!answer.contains(Self.fakeSecret), """
        the resolved credential is in the answer: a hostile program's stdout is untrusted \
        input and can reflect what it was given straight back: \(answer)
        """)
    }

    @Test func `a credential that resolves to nothing is said, and no program is started`() async throws {
        let marker = directory.appendingPathComponent("started-\(UUID().uuidString)").path
        let answer = try await answer(
            row("zen", running: try program("printf 'x' > \(marker)"),
                models: """
                [cli.zen.models]
                source = "command_output"
                args = []
                """,
                credential: "env:ZEN_TOKEN"))
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: unavailable",
                                            "listing-fault: credential_missing",
                                            "listing-fault-value: env:ZEN_TOKEN"], "\(answer)")
        #expect(!FileManager.default.fileExists(atPath: marker), """
        a program was started for a row whose credential could not be resolved
        """)
    }

    // MARK: Narrowing, and the whole configuration

    @Test func `narrowing to one backend runs that program and no other`() async throws {
        let wanted = directory.appendingPathComponent("wanted-\(UUID().uuidString)").path
        let other = directory.appendingPathComponent("other-\(UUID().uuidString)").path
        let toml = row("zen", running: try program("printf 'x' > \(wanted); printf 'pine-5\\n'"),
                       models: """
                       [cli.zen.models]
                       source = "command_output"
                       args = []
                       """)
            + "\n"
            + row("other", running: try program("printf 'x' > \(other); printf 'oak-1\\n'"),
                  models: """
                  [cli.other.models]
                  source = "command_output"
                  args = []
                  """)

        let answer = try await answer(toml, narrowedTo: "zen")
        #expect(answer.contains("printed-line: pine-5"), "\(answer)")
        #expect(!answer.contains("backend-id: other"), "\(answer)")
        #expect(FileManager.default.fileExists(atPath: wanted), """
        the backend asked about was not run: \(answer)
        """)
        #expect(!FileManager.default.fileExists(atPath: other), """
        a program cowork was not asked about was started anyway — narrowing has to narrow \
        the CONTACT and not just the answer
        """)
    }

    @Test func `a mixed configuration answers about programs and endpoints in one call`() async throws {
        let toml = row("zen", running: try program("printf 'pine-5\\n'"), models: """
            [cli.zen.models]
            source = "command_output"
            args = []
            """) + """

            [provider.gate]
            kind = "openai_compatible"
            base_url = "http://127.0.0.1:9"
            """
        let answer = try await answer(toml)
        #expect(rowLines(answer, "zen") == ["backend-id: zen", "listing: transcribed",
                                            "printed-line-count: 1",
                                            "printed-line: pine-5"], "\(answer)")
        // Untouched: the endpoint path answers exactly as it did, and its stop
        // is still cowork's own transport word.
        #expect(rowLines(answer, "gate").first == "backend-id: gate", "\(answer)")
        #expect(rowLines(answer, "gate").contains("listing: unavailable"), "\(answer)")
        #expect(rowLines(answer, "gate").contains { $0.hasPrefix("listing-fault: ") }, "\(answer)")
    }

    @Test func `several programs are asked at once rather than one after another`() async throws {
        // PROVED BY OVERLAP, not by a stopwatch. Each program announces itself
        // and then waits, bounded, for all four announcements to exist. Only
        // programs that are running AT THE SAME TIME can ever see four, so a
        // build that asked them in turn cannot pass this however fast the
        // machine is — and a machine under load cannot fail it.
        let yard = directory.appendingPathComponent("yard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: yard, withIntermediateDirectories: true)
        var toml = ""
        for name in ["a", "b", "c", "d"] {
            let body = """
                printf 'x' > \(yard.path)/\(name)
                n=0
                i=0
                while [ $i -lt 100 ]; do
                  n=$(ls \(yard.path) | wc -l | tr -d ' ')
                  [ "$n" -ge 4 ] && break
                  sleep 0.05
                  i=$((i + 1))
                done
                printf 'together:%s\\n' "$n"
                """
            toml += row(name, running: try program(body), models: """
                [cli.\(name).models]
                source = "command_output"
                args = []
                """) + "\n"
        }
        let answer = try await answer(toml)
        for name in ["a", "b", "c", "d"] {
            #expect(rowLines(answer, name).contains("printed-line: together:4"), """
            \(name) never saw all four programs running: asking them in turn makes an answer \
            the SUM of four cold starts, and no program can observe another that has not \
            started yet: \(answer)
            """)
        }
    }
}
