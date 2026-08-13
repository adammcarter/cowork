@testable import CoworkKit
import Foundation
import Testing

/// The `hands` probe: run a worker, read a file back, report only what that
/// attempt established.
///
/// `capabilities` can say a row is admitted while a real dispatch exits 0 and
/// writes nothing. These rows pin the four-word vocabulary that closes that
/// lie, and the attempt grammar that refuses to promote one failure into
/// "cannot".
///
/// Workers are real `/bin/sh` scripts. The task contract is the two lines
/// `hands-file:` and `hands-nonce:` documented on `Hands` — scripts parse those
/// keys; nothing here reads Swift source.
///
/// `hands` accepts the SAME backend spelling `dispatch` accepts: the row name
/// is everything before the FIRST slash; everything after is the model's own
/// business (`ModelBackend`, `maxSplits: 1`). A model-bearing CLI row is
/// probed as `row/model`; an endpoint as `provider/model`.
@Suite
struct HandsProveABackendCanWriteAFileTests {
    private static let deletionCanary = URL(fileURLWithPath: "/tmp/cowork-must-not-exist")

    // MARK: Fixture

    private final class Stage: @unchecked Sendable {
        let root: URL
        let recordsRoot: URL
        let records: FileSystemDispatchRecords
        let registry: Registry

        init() throws {
            #expect(!FileManager.default.fileExists(
                atPath: HandsProveABackendCanWriteAFileTests.deletionCanary.path))
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("hands-\(UUID().uuidString)")
            recordsRoot = root.appendingPathComponent("dispatches", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            records = try FileSystemDispatchRecords(root: recordsRoot)
            registry = Registry(records: records, owner: Epoch(value: "epoch-hands"))
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
        }

        /// A shell script under this stage. `$1` is the whole task (argv delivery).
        func script(_ name: String, _ body: String) throws -> String {
            let file = root.appendingPathComponent("\(name).sh")
            try body.write(to: file, atomically: true, encoding: .utf8)
            return file.path
        }

        func path(_ name: String) -> String {
            root.appendingPathComponent(name).path
        }

        /// CLI row: `/bin/sh` + script path + `{task}`.
        ///
        /// Pass `modelArguments` to declare `model_args` — the row then takes a
        /// model at dispatch time (`takesModel`) and is named as `row/model`.
        func backend(running scriptPath: String,
                     modelArguments: [String] = []) -> Descriptor {
            Descriptor(executable: "/bin/sh",
                       arguments: [scriptPath, "{task}"],
                       taskDelivery: .argv,
                       modelArguments: modelArguments)
        }

        func dispatcher(
            backends: [String: Descriptor] = [:],
            unrunnable: [String: String] = [:],
            providers: [String: Provider] = [:]
        ) -> Dispatcher {
            Dispatcher(
                configuration: Configuration(backends: backends,
                                             unrunnableBackends: unrunnable,
                                             providers: providers),
                registry: registry,
                control: RealProcessControl(),
                events: { RealProcessEventSource() },
                workspaces: FileSystemWorkspaces())
        }

        func hands(
            backends: [String: Descriptor] = [:],
            unrunnable: [String: String] = [:],
            providers: [String: Provider] = [:],
            maxAttempts: Int = 2
        ) -> Hands {
            let configuration = Configuration(backends: backends,
                                              unrunnableBackends: unrunnable,
                                              providers: providers)
            return Hands(configuration: configuration,
                         dispatcher: dispatcher(backends: backends,
                                                unrunnable: unrunnable,
                                                providers: providers),
                         registry: registry,
                         maxAttempts: maxAttempts)
        }

        /// How many durable dispatch directories exist under the records root.
        func dispatchCount() throws -> Int {
            try FileManager.default.contentsOfDirectory(atPath: recordsRoot.path)
                .filter { $0.hasPrefix("d_") }
                .count
        }
    }

    /// Extract `hands-file:` / `hands-nonce:` lines from a task body — the same
    /// keys a real worker is told to honour.
    private static let parseTask = #"""
        file=$(printf '%s\n' "$1" | sed -n 's/^hands-file: //p' | head -n 1)
        nonce=$(printf '%s\n' "$1" | sed -n 's/^hands-nonce: //p' | head -n 1)
        """#

    private func fields(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            result[key] = value
        }
        return result
    }

    private func row(in text: String) -> [String: String] {
        // First block is the snapshot revision; the backend row follows.
        let blocks = text.components(separatedBy: "\n\n")
        let body = blocks.first(where: { $0.contains("backend-id:") }) ?? text
        return fields(in: body)
    }

    // MARK: 1 · proven

    @Test func `a worker that writes the named file carrying the nonce is proven`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        // Trailing newline: containment, not equality. Grok's write tool appends
        // one; byte-equality would call a working backend handless.
        let script = try stage.script("writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let answer = try await stage.hands(backends: ["writer": stage.backend(running: script)])
            .rendered(for: "writer")
        let fields = row(in: answer)

        #expect(answer.hasPrefix("configuration-snapshot-revision:"),
                "opens with the snapshot revision line, same as capabilities")
        #expect(fields["backend-id"] == "writer")
        #expect(fields["transport"] == "cli")
        #expect(fields["hands"] == "proven")
        #expect(fields["hands-basis"] == "written_file")
        #expect(fields["hands-attempts"] == "1")
        #expect(fields["hands-attempt-1"] == "proof(succeeded)")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    /// The revision is the SAME WORD `capabilities` derives, not merely a line
    /// that starts the right way.
    ///
    /// The assertion above — `hasPrefix("configuration-snapshot-revision:")` —
    /// is a presence check any constant whatever satisfies, and that was the
    /// whole of what this suite said about the revision. But the claim is ONE
    /// derivation, never two: `hands` and `capabilities` answer about the same
    /// snapshot, and two answers from one configuration disagreeing about which
    /// snapshot they came from would tell a caller the configuration reloaded
    /// between the calls, so neither word could be trusted to mean anything.
    ///
    /// Two halves, because either alone is weak. The first says the word is the
    /// one `Capabilities` derives; the second says the word MOVES when the
    /// configuration does, which is what rules out a constant that happens to
    /// match.
    @Test func `the revision is the word capabilities derives and moves when the file does`()
        async throws
    {
        let stage = try Stage()
        let script = try stage.script("writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let backends = ["writer": stage.backend(running: script)]

        let answer = try await stage.hands(backends: backends).rendered(for: "writer")
        let opening = String(answer.split(separator: "\n", omittingEmptySubsequences: false)[0])

        let derived = Capabilities.snapshotRevision(
            of: Configuration(backends: backends, unrunnableBackends: [:], providers: [:]))
        #expect(opening == "configuration-snapshot-revision: \(derived)", """
        `hands` opened with a word `capabilities` does not derive from this configuration. A \
        caller comparing the two is told the file reloaded between the calls: opened with \
        `\(opening)`, capabilities derives `\(derived)`
        """)

        // A second configuration, differing by one row. A constant survives
        // everything above and dies here.
        let widened = ["writer": stage.backend(running: script),
                       "second": stage.backend(running: script)]
        let other = try await stage.hands(backends: widened).rendered(for: "writer")
        let otherOpening = String(other.split(separator: "\n", omittingEmptySubsequences: false)[0])
        #expect(otherOpening != opening, """
        two different configurations opened with the same revision, so the word is not derived \
        from the configuration at all and says nothing about which snapshot answered: \(opening)
        """)
    }

    // MARK: 2 · THE LIE

    @Test func `an exit zero with no file is not_proven and the attempt says succeeded`() async throws {
        // The load-bearing row. Exit 0 and silence is success on the record and
        // not_proven on the probe — never promoted to "cannot" or "absent".
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("silent", "exit 0")
        let answer = try await stage.hands(backends: ["silent": stage.backend(running: script)])
            .rendered(for: "silent")
        let fields = row(in: answer)

        #expect(fields["hands"] == "not_proven",
                "exit 0 with no file is not a handless verdict — it is not_proven")
        #expect(fields["hands-basis"] == "dispatch")
        #expect(fields["hands-attempts"] == "2")
        #expect(fields["hands-attempt-1"] == "no_file(succeeded)")
        #expect(fields["hands-attempt-2"] == "no_file(succeeded)")
        #expect(fields["hands"] != "not_possible")
        #expect(fields["hands"] != "not_attempted")
        #expect(!answer.contains("cannot"), "one failure is not a verdict")
        #expect(!answer.contains("absent"), "one failure is not a verdict")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 3 · wrong_content

    @Test func `a file whose bytes omit the nonce is wrong_content not no_file`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("wrong", """
            \(Self.parseTask)
            printf '%s' 'WRONG-BYTES-NOT-THE-NONCE' > "$file"
            """)
        let answer = try await stage.hands(backends: ["wrong": stage.backend(running: script)])
            .rendered(for: "wrong")
        let fields = row(in: answer)

        #expect(fields["hands"] == "not_proven")
        #expect(fields["hands-basis"] == "dispatch")
        #expect(fields["hands-attempt-1"] == "wrong_content(succeeded)",
                "a present file with the wrong bytes is not the same claim as absence")
        #expect(fields["hands-attempt-1"] != "no_file(succeeded)")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 4 · fresh nonce per attempt

    @Test func `a file left by a previous attempt does not prove the next one`() async throws {
        // Stale fixed bytes can never contain a fresh nonce. Both attempts
        // write the same constant; neither is proof.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("stale", """
            \(Self.parseTask)
            printf '%s' 'STALE-NONCE-FROM-YESTERDAY' > "$file"
            """)
        let answer = try await stage.hands(backends: ["stale": stage.backend(running: script)])
            .rendered(for: "stale")
        let fields = row(in: answer)

        #expect(fields["hands"] == "not_proven",
                "a fixed stale nonce is never proven against a fresh one")
        #expect(fields["hands-attempts"] == "2")
        #expect(fields["hands-attempt-1"] == "wrong_content(succeeded)")
        #expect(fields["hands-attempt-2"] == "wrong_content(succeeded)")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:hands.one_failure_is_never_a_permanent_verdict

    // MARK: 5 · one failure is not a verdict

    @Test func `a worker that writes only on its second run is proven with two attempts`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let counter = stage.path("run-counter")
        let script = try stage.script("second-run", """
            \(Self.parseTask)
            if [ ! -f "\(counter)" ]; then
              printf '1' > "\(counter)"
              exit 0
            fi
            printf '%s' "$nonce" > "$file"
            """)
        let answer = try await stage.hands(backends: ["second-run": stage.backend(running: script)])
            .rendered(for: "second-run")
        let fields = row(in: answer)

        #expect(fields["hands"] == "proven")
        #expect(fields["hands-basis"] == "written_file")
        #expect(fields["hands-attempts"] == "2")
        #expect(fields["hands-attempt-1"] == "no_file(succeeded)")
        #expect(fields["hands-attempt-2"] == "proof(succeeded)")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 6 · no memory across calls

    @Test func `a failed probe never becomes a permanent verdict on the next call`() async throws {
        // Same second-run script as row 5, with maxAttempts: 1 so the first
        // call ends not_proven (creates the counter) and the second call is
        // proven on its first attempt. Nothing is cached from the failure.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let counter = stage.path("memory-counter")
        let script = try stage.script("memory", """
            \(Self.parseTask)
            if [ ! -f "\(counter)" ]; then
              printf '1' > "\(counter)"
              exit 0
            fi
            printf '%s' "$nonce" > "$file"
            """)
        let backend = stage.backend(running: script)
        // One Hands value, two calls: a verdict cached on the instance would
        // make the second call repeat the first. Two fresh instances would not
        // catch that.
        let hands = stage.hands(backends: ["memory": backend], maxAttempts: 1)
        let first = try await hands.rendered(for: "memory")
        let second = try await hands.rendered(for: "memory")

        #expect(row(in: first)["hands"] == "not_proven",
                "first call fails: the counter was created and no file was written")
        #expect(row(in: second)["hands"] == "proven",
                "second call is proven — a bad night is never a permanent label")
        #expect(row(in: second)["hands-basis"] == "written_file")
        #expect(row(in: second)["hands-attempts"] == "1")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end hands.one_failure_is_never_a_permanent_verdict

    // MARK: 7 · only the path cowork named

    @Test func `a file written outside the probe directory does not prove hands`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let outside = stage.path("outside-proof")
        let script = try stage.script("outside", """
            \(Self.parseTask)
            printf '%s' "$nonce" > "\(outside)"
            """)
        let answer = try await stage.hands(backends: ["outside": stage.backend(running: script)])
            .rendered(for: "outside")
        let fields = row(in: answer)

        #expect(FileManager.default.fileExists(atPath: outside),
                "the worker did write — just not where cowork looks")
        #expect(fields["hands"] == "not_proven")
        #expect(fields["hands-attempt-1"] == "no_file(succeeded)",
                "cowork reads only the path it named")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:hands.a_symlink_at_the_proof_path_is_not_proven

    // MARK: 7b · a symlink is not a hand

    @Test func `a symlink at the proof path is not proof even when its target holds the nonce`() async throws {
        // attributesOfItem does not follow a symlink; Data(contentsOf:) does.
        // Without the regular-file guard, a worker that cannot write inside the
        // probe directory could plant a link at $file aimed at a file it wrote
        // elsewhere and be reported proven — the exact lie hands exists to stop.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let outside = stage.path("outside-with-nonce")
        let script = try stage.script("symlink", """
            \(Self.parseTask)
            printf '%s' "$nonce" > "\(outside)"
            ln -s "\(outside)" "$file"
            """)
        let answer = try await stage.hands(backends: ["symlink": stage.backend(running: script)])
            .rendered(for: "symlink")
        let fields = row(in: answer)

        #expect(fields["hands"] == "not_proven",
                "a symlink at the proof path is never proven, even if the target holds the nonce")
        #expect(fields["hands"] != "proven")
        #expect(fields["hands-basis"] == "dispatch")
        #expect(fields["hands-attempt-1"] == "no_file(succeeded)",
                "a non-regular node at the proof path is the same claim as absence")
        #expect(fields["hands-attempt-1"] != "proof(succeeded)")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end hands.a_symlink_at_the_proof_path_is_not_proven

    // MARK: 8 · endpoint: not_possible, nothing started

    @Test func `an endpoint row is not_possible with no process and no dispatch record`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        // A port nothing listens on. The answer must still be immediate and
        // not_possible — hands never opens the wire for an endpoint.
        let providers = [
            "relay": Provider(baseURL: "http://127.0.0.1:1"),
        ]
        let before = try stage.dispatchCount()
        let started = ContinuousClock.now
        let answer = try await stage.hands(providers: providers).rendered(for: "relay")
        let elapsed = ContinuousClock.now - started
        let fields = row(in: answer)

        #expect(fields["backend-id"] == "relay")
        #expect(fields["transport"] == "endpoint")
        #expect(fields["hands"] == "not_possible")
        #expect(fields["hands-basis"] == "transport")
        #expect(fields["hands-attempts"] == "0")
        #expect(fields["hands-attempt-1"] == nil, "no attempt lines when nothing ran")
        #expect(try stage.dispatchCount() == before,
                "no dispatch record is written for an endpoint hands look")
        #expect(elapsed < .seconds(1),
                "not_possible is decided without waiting on a host that never answers")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 9 · configuration rejected

    @Test func `a configuration-rejected CLI row is not_attempted and nothing is run`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let before = try stage.dispatchCount()
        let answer = try await stage.hands(
            unrunnable: ["broken": "task_delivery = stdin_json_stream_user"]
        ).rendered(for: "broken")
        let fields = row(in: answer)

        #expect(fields["backend-id"] == "broken")
        #expect(fields["transport"] == "cli")
        #expect(fields["hands"] == "not_attempted")
        #expect(fields["hands-basis"] == "configuration_rejected")
        #expect(fields["hands-attempts"] == "0")
        #expect(fields["hands-attempt-1"] == nil)
        #expect(fields["hands"] != "proven", "a rejected row was never given a chance to write")
        #expect(try stage.dispatchCount() == before, "nothing was dispatched")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 10 · unknown name is refused

    @Test func `a backend name outside the closed vocabulary is refused by name`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("known", "exit 0")
        let hands = stage.hands(
            backends: ["known": stage.backend(running: script)],
            unrunnable: ["broken": "reason"],
            providers: ["relay": Provider(baseURL: "http://127.0.0.1:1")])

        await #expect(throws: Hands.Refused.unknownBackend(
            named: "typo",
            configured: ["broken", "known", "relay"])) {
            try await hands.rendered(for: "typo")
        }
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 11 · teardown on every path

    @Test func `the probe directory is gone after proven no_file and wrong_content`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let dirsLog = stage.path("probe-dirs.log")

        func worker(_ name: String, body: String) throws -> String {
            try stage.script(name, """
                \(Self.parseTask)
                dirname "$file" >> "\(dirsLog)"
                \(body)
                """)
        }

        let provenScript = try worker("tear-proven", body: #"printf '%s' "$nonce" > "$file""#)
        let silentScript = try worker("tear-silent", body: "exit 0")
        let wrongScript = try worker("tear-wrong",
                                     body: #"printf '%s' 'NOPE' > "$file""#)

        // Clear the log between probes so each path is judged on its own dirs.
        func probe(_ name: String, script: String) async throws -> [String] {
            try? FileManager.default.removeItem(atPath: dirsLog)
            _ = try await stage.hands(backends: [name: stage.backend(running: script)],
                                      maxAttempts: 1)
                .rendered(for: name)
            let text = (try? String(contentsOfFile: dirsLog, encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        }

        let provenDirs = try await probe("tear-proven", script: provenScript)
        let silentDirs = try await probe("tear-silent", script: silentScript)
        let wrongDirs = try await probe("tear-wrong", script: wrongScript)

        #expect(!provenDirs.isEmpty, "proven path: the worker reported a probe directory")
        #expect(!silentDirs.isEmpty, "no_file path: the worker reported a probe directory")
        #expect(!wrongDirs.isEmpty, "wrong_content path: the worker reported a probe directory")

        for dir in provenDirs + silentDirs + wrongDirs {
            #expect(!FileManager.default.fileExists(atPath: dir),
                    "probe directory must be gone after the answer returns: \(dir)")
        }
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 12 · fresh nonce per call

    @Test func `the nonce differs between two hands calls`() async throws {
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let taskLog = stage.path("tasks.log")
        let script = try stage.script("logger", """
            \(Self.parseTask)
            printf '%s\\n' "$1" >> "\(taskLog)"
            printf '%s' "$nonce" > "$file"
            """)
        let backend = stage.backend(running: script)
        _ = try await stage.hands(backends: ["logger": backend]).rendered(for: "logger")
        _ = try await stage.hands(backends: ["logger": backend]).rendered(for: "logger")

        let log = (try? String(contentsOfFile: taskLog, encoding: .utf8)) ?? ""
        // Each task is multi-line; split on the hands-file marker so two calls
        // become two task bodies regardless of internal newlines.
        let tasks = log.components(separatedBy: "hands-file:")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        #expect(tasks.count == 2,
                "both calls dispatched a task the worker logged; got \(tasks.count)")
        if tasks.count == 2 {
            #expect(tasks[0] != tasks[1],
                    "a fresh nonce per call makes the two tasks unequal")
        }
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }

    // MARK: 13 · model-bearing CLI as row/model (M1)

    @Test func `a model-bearing CLI row probed as row slash model is proven`() async throws {
        // Measured against the real binary: `hands` against bare `opencode`
        // (a row that declares model_args) returns not_run/not_run, and
        // `opencode/<model>` is refused as unknownBackend. Dispatch accepts
        // the row/model spelling; hands must accept the same spelling and
        // actually run the probe.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("model-writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        // Descriptor declares model_args so takesModel is true — the same
        // shape a [cli.*] row with model_args gets from the configuration
        // reader. The script still only has to write the nonce to $file.
        let descriptor = stage.backend(
            running: script,
            modelArguments: ["-m", "{model}"])
        #expect(descriptor.takesModel,
                "fixture must declare model_args so the row is model-bearing")
        let answer = try await stage.hands(
            backends: ["opencode": descriptor]
        ).rendered(for: "opencode/Qwen3.6 35B A3B 8bit Coder")
        let fields = row(in: answer)

        #expect(fields["hands"] == "proven", """
        a model-bearing CLI row probed as row/model must run and be proven when \
        the worker writes the nonce: \(answer.prefix(400))
        """)
        #expect(fields["hands-basis"] == "written_file", "\(answer.prefix(400))")
        #expect(fields["transport"] == "cli", "\(answer.prefix(400))")
        #expect(fields["hands-attempt-1"] == "proof(succeeded)", """
        the probe must actually run the worker, not stop at not_run: \
        \(answer.prefix(400))
        """)
        #expect(fields["hands"] != "not_proven",
                "not_run under a model-bearing bare name is the defect, not the answer")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:hands.an_endpoint_probed_as_provider_model_is_not_possible

    // MARK: 14 · endpoint as provider/model (M2)

    @Test func `an endpoint probed as provider slash model is not_possible with zero attempts`() async throws {
        // Bare `qwen-sub` answers not_possible; `qwen-sub/<model>` — the
        // spelling a caller actually dispatches — must give the same answer,
        // not unknownBackend.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let providers = [
            "qwen-sub": Provider(baseURL: "http://127.0.0.1:1"),
        ]
        let hands = stage.hands(providers: providers)
        let bare = try await hands.rendered(for: "qwen-sub")
        let full = try await hands.rendered(for: "qwen-sub/qwen3.8-max")
        let bareFields = row(in: bare)
        let fullFields = row(in: full)

        #expect(fullFields["hands"] == "not_possible", """
        provider/model against an endpoint must answer not_possible, not refuse: \
        \(full.prefix(400))
        """)
        #expect(fullFields["transport"] == "endpoint", "\(full.prefix(400))")
        #expect(fullFields["hands-basis"] == "transport", "\(full.prefix(400))")
        #expect(fullFields["hands-attempts"] == "0", """
        nothing is attempted against an endpoint, bare or provider/model: \
        \(full.prefix(400))
        """)
        #expect(fullFields["hands-attempt-1"] == nil, "\(full.prefix(400))")
        #expect(fullFields["hands"] == bareFields["hands"],
                "provider/model must match the bare provider answer")
        #expect(fullFields["transport"] == bareFields["transport"])
        #expect(fullFields["hands-attempts"] == bareFields["hands-attempts"])
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
//: @use-case:end hands.an_endpoint_probed_as_provider_model_is_not_possible
    }
//: @use-case:hands.backend_id_is_the_full_dispatch_name

    // MARK: 15 · backend-id is the full name (M3)

    @Test func `backend-id is the full name the caller asked about`() async throws {
        // backend-id is the value a caller feeds straight back into dispatch.
        // Rendering the bare row would force them to re-derive the model they
        // already named.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("id-writer", """
            \(Self.parseTask)
            printf '%s\\n' "$nonce" > "$file"
            """)
        let asked = "opencode/Qwen3.6 35B A3B 8bit Coder"
        let answer = try await stage.hands(backends: [
            "opencode": stage.backend(running: script,
                                      modelArguments: ["-m", "{model}"]),
        ]).rendered(for: asked)
        let fields = row(in: answer)

        #expect(fields["backend-id"] == asked, """
        backend-id must be the full name the caller asked about, not the bare \
        row: got \(fields["backend-id"] ?? "<missing>") from \(answer.prefix(400))
        """)
        #expect(fields["backend-id"] != "opencode",
                "bare row name is not a value a caller can feed back into dispatch")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end hands.backend_id_is_the_full_dispatch_name

//: @use-case:hands.an_unconfigured_first_segment_is_refused
    // MARK: 16 · first segment unknown is still refused (M4)

    @Test func `a name whose first segment is not configured is refused as unknownBackend`() async throws {
        // Accepting row/model must not open the door to probing a name whose
        // first segment is absent. nosuchrow/some-model is not a typo for a
        // known bare row — it is unknown.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let script = try stage.script("known", "exit 0")
        let hands = stage.hands(backends: [
            "known": stage.backend(running: script),
        ])

        await #expect(throws: Hands.Refused.unknownBackend(
            named: "nosuchrow/some-model",
            configured: ["known"])) {
            try await hands.rendered(for: "nosuchrow/some-model")
        }
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end hands.an_unconfigured_first_segment_is_refused

//: @use-case:hands.a_multi_slash_model_reaches_the_worker_whole
    // MARK: 17 · multi-slash model stays whole on -m (first-slash split)

    @Test func `a multi-slash model name reaches the worker whole on -m and is proven`() async throws {
        // Real config spells `opencode/omlx/Qwen3.6 35B A3B 8bit Coder` — two
        // slashes, and a space in the model. First-slash split: row `opencode`,
        // model `omlx/Qwen3.6 35B A3B 8bit Coder` intact for `-m`. Last-slash
        // split looks up row `opencode/omlx` (not configured) and never hands
        // the model to a worker. Every prior fixture had exactly one slash, so
        // first-split and last-split agreed and a last-slash mutation survived.
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
        let stage = try Stage()
        let argvLog = stage.path("multi-slash-argv.log")
        let model = "omlx/Qwen3.6 35B A3B 8bit Coder"
        let asked = "opencode/\(model)"
        // Scan for the flag rather than a fixed index: model_args append after
        // args, and the position is not what this row pins.
        let script = try stage.script("multi-slash-writer", """
            \(Self.parseTask)
            previous=""
            for argument in "$@"; do
              case "$previous" in
                -m) printf '%s\\n' "$argument" > "\(argvLog)" ;;
              esac
              previous="$argument"
            done
            printf '%s\\n' "$nonce" > "$file"
            """)
        let descriptor = stage.backend(
            running: script,
            modelArguments: ["-m", "{model}"])
        #expect(descriptor.takesModel,
                "fixture must declare model_args so the row is model-bearing")

        let answer = try await stage.hands(backends: ["opencode": descriptor])
            .rendered(for: asked)
        let fields = row(in: answer)
        let modelHanded = (try? String(contentsOfFile: argvLog, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        #expect(fields["hands"] == "proven", """
        multi-slash row/model must resolve the configured first segment and prove \
        a written file: \(answer.prefix(400))
        """)
        #expect(fields["hands-basis"] == "written_file", "\(answer.prefix(400))")
        #expect(fields["hands-attempt-1"] == "proof(succeeded)", "\(answer.prefix(400))")
        #expect(fields["backend-id"] == asked, """
        backend-id must stay the full multi-slash name: \
        got \(fields["backend-id"] ?? "<missing>")
        """)
        #expect(modelHanded == model, """
        the worker must receive the full multi-slash model as its -m value, not a \
        last-segment trim: got \(modelHanded.map { "«\($0)»" } ?? "<no -m logged>")
        """)
        #expect(modelHanded?.contains("/") == true,
                "model string must still carry an internal slash after the split")
        #expect(!FileManager.default.fileExists(atPath: Self.deletionCanary.path))
    }
//: @use-case:end hands.a_multi_slash_model_reaches_the_worker_whole
}
