import Foundation
import Testing

/// The journey for
/// `monitor.a_command_is_minted_only_where_there_is_something_to_watch` and
/// `monitor.a_command_that_cannot_watch_says_so_rather_than_exiting_in_silence`.
///
/// **A command cowork mints is a command cowork is telling an agent to run.**
/// Every non-terminal dispatch reply carries one, from two sites that do not
/// agree with each other:
///
/// ```
///   Status.swift:273     if !state.isTerminal { … MonitorDirective.rendered }
///   main.swift:1126      inside directing(_:) — UNCONDITIONALLY, no gate at all
/// ```
///
/// Neither gate asks the only question that decides whether the command can
/// work: is there a mirror to watch? `Registry.swift:276` `prepareLiveMirror` is
/// what writes `.monitors/<token>`, the file the command resolves, and it is
/// called from exactly one place — `Dispatcher.swift:1087`, on the process path.
/// An ENDPOINT dispatch never reaches it, so `.monitors/<token>` is never
/// written for one, and the command minted into its reply resolves nothing.
///
/// Measured by the user against the built binary: running the minted command for
/// an endpoint dispatch produced ZERO BYTES and exited 66. Both halves are
/// defects and they close different holes, so both are asserted here.
///
/// **The mint.** `MonitorDirective.rendered(for:)` already resolves the records
/// root the command itself will use — `COWORK_RECORDS` or `~/.cowork/dispatches`
/// (`LiveMirror.swift:157`) — so it can ask whether the token resolves under that
/// same root, and answer nothing when it does not. Using the SAME resolution as
/// the command is what makes the mint and the command unable to disagree. It also
/// closes a second hole nobody staged: `Registry.swift:288` `removeLiveArtifacts`
/// deletes the token at settlement, so a dispatch that ended between the launch
/// and the mint reply gets a command that was dead before it was written.
///
/// **The command.** A caller who copied the command while it worked can still run
/// it afterwards, and no mint-side gate can reach that caller. `MonitorDirective.
/// run` answers an unresolvable token with `return 66` and not one byte
/// (`LiveMirror.swift:170` and `:172`), which is the one answer it must not give.
/// The spelling already exists next door: `observe()` says
/// `monitor: records root unavailable: <path>` before returning 66
/// (`LiveMirror.swift:285`), and `record unavailable: <id>` is stated for a token
/// that resolves to no record. Only the token that resolves to nothing is silent.
@Suite(.serialized)
struct AMintedMonitorCommandIsOneThatWorksJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint
    private let environment: [String: String]
    private let records: URL

    /// Conspicuous and inert. The endpoint answers a question and the CLI worker
    /// prints one token and then holds still.
    private static let endpointAnswer = "MONITOR-MINT-ANSWER"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "minting",
                                    replying: completionResponse(saying: Self.endpointAnswer),
                                    servingUpTo: 3)
        try endpoint.start()
        let sleeper = try stage.script("mint-sleeper", """
        printf 'MONITOR-MINT-WORKER-RUNNING\\n'
        sleep 20
        """)
        environment = try stage.configured("""
        [cli.mint-sleeper]
        executable = "/bin/sh"
        args = ["\(sleeper)", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:\(endpoint.port)"
        kind = "openai_compatible"

        """)
        records = URL(fileURLWithPath: environment["COWORK_RECORDS"] ?? "")
    }

    /// The `monitor: ` line of a reply, if it carries one. By line prefix rather
    /// than by `fact`, because `monitor-bound: ` starts the same way and the
    /// claim here is about the unbounded form an agent is told to run.
    private func mintedCommand(in reply: String) -> String? {
        reply.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix("monitor: ") }
            .map { String($0.dropFirst("monitor: ".count)) }
    }

    /// Whether the file the minted command resolves exists for this dispatch.
    private func tokenResolves(_ id: String) -> Bool {
        let token = records.appendingPathComponent(".monitors")
            .appendingPathComponent(monitorToken(for: id))
        guard let named = try? String(contentsOf: token, encoding: .utf8) else { return false }
        return !named.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The same encoding `MonitorDirective.token(for:)` uses, written out here so
    /// the journey resolves the file by the product's rule rather than by reading
    /// the product's own function back at it.
    private func monitorToken(for id: String) -> String {
        let encoded = id.unicodeScalars.map { String($0.value, radix: 36) }.joined()
        return String((encoded + String(repeating: "M", count: 24)).prefix(24))
    }

    // MARK: The mint

    /// Which kind of dispatch, and whether a live mirror exists for it. Two arms
    /// because the rule is a DERIVATION — a command is minted where there is
    /// something to watch — and an arm that only ever saw the endpoint would pass
    /// on a build that had simply stopped minting the line at all.
    struct Kind: Sendable, CustomTestStringConvertible {
        let backend: String
        let hasLiveMirror: Bool
        var testDescription: String { hasLiveMirror ? "cli, mirrored" : "endpoint, unmirrored" }
    }

    private static let kinds = [
        Kind(backend: "mint-sleeper", hasLiveMirror: true),
        Kind(backend: "omlx/qwen", hasLiveMirror: false),
    ]

//: @use-case:monitor.a_command_is_minted_only_where_there_is_something_to_watch
    @Test(arguments: kinds)
    func `a monitor command is minted only where a mirror exists to watch`(_ kind: Kind) throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        var resolved: Bool?

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "MONITOR-MINT JOURNEY: is there anything to watch",
                          "backend": kind.backend, "workspace": NSNull()]) },
            { replies in
                resolved = self.tokenResolves(minted(replies, at: 2))
                return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
        ], environment: environment)

        let mint = try #require(replies[2]).text
        #expect(!(replies[2]?.isError ?? true), "the fixture never dispatched: \(mint)")

        // THE STAGING, read off the filesystem rather than assumed from the
        // backend's kind. If this ever stops holding, the assertion below is
        // about a world that no longer exists and must fail as a fixture.
        let expected = kind.hasLiveMirror ? "exists" : "does not exist"
        let saw = resolved == true ? "does" : "does not"
        #expect(resolved == kind.hasLiveMirror, """
        the fixture assumed `.monitors/<token>` \(expected) for a \(kind.testDescription) \
        dispatch and it \(saw). `prepareLiveMirror` (`Registry.swift:276`) is called from one \
        place only, `Dispatcher.swift:1087` on the process path
        """)

        // THE MEASUREMENT. A minted command is an instruction, and cowork does
        // not instruct a caller to run something it has established cannot work.
        let command = mintedCommand(in: mint)
        let carries = command == nil ? "carries no" : "carries a"
        let ought = kind.hasLiveMirror ? "IS" : "is NOT"
        let because = kind.hasLiveMirror
            ? """
            A dispatch with a live mirror must still be watchable — a fix that removed the \
            line everywhere would satisfy the other arm and take the feature away.
            """
            : """
            `MonitorDirective.rendered(for:)` mints unconditionally and `main.swift:1126` \
            gates on nothing at all, so an endpoint dispatch is handed a command that \
            resolves nothing, prints nothing, and exits 66 in silence.
            """
        #expect((command != nil) == kind.hasLiveMirror, """
        this \(kind.testDescription) dispatch \(carries) `monitor: ` line, and there \(ought) \
        a mirror to watch. \(because) Reply: \(mint)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end monitor.a_command_is_minted_only_where_there_is_something_to_watch

    // MARK: The command

    /// The caller no mint-side gate can reach: one who copied the command while
    /// it worked and runs it after the dispatch settled.
    ///
    /// `removeLiveArtifacts` (`Registry.swift:288`) deletes `.monitors/<token>`
    /// at settlement — `LiveMirrorJourney`'s `seal removes the token index after
    /// proving it resolved while live` is the standing proof that it does. So this
    /// is the ordinary end of every dispatch, not an exotic staging, and it is the
    /// state in which the command answers with nothing whatever.
//: @use-case:monitor.a_command_that_cannot_watch_says_so_rather_than_exiting_in_silence
    @Test func `a monitor command that cannot resolve its token says why`() throws {
        #expect(canaryIsAbsent)
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            #expect(canaryIsAbsent)
        }
        var copied: String?
        var stillResolves: Bool?
        var observed = ""
        var status: Int32?

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "MONITOR-MINT JOURNEY: settle, then be watched too late",
                          "backend": "mint-sleeper", "workspace": NSNull()]) },
            { replies in
                copied = replies[2]?.text
                return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
        ], environment: environment)

        let identifier = minted(replies, at: 2)
        let rendering = try #require(copied, "the fixture never got a reply to copy from")
        #expect(fact("state", in: try #require(replies[4]).text) == "cancelled",
                "the staging holds only if the dispatch really settled: \(replies[4] ?? [:])")
        stillResolves = tokenResolves(identifier)
        #expect(stillResolves == false, """
        the token index still resolves after settlement, so this test is not exercising an \
        unresolvable token at all — `removeLiveArtifacts` (`Registry.swift:288`) must have \
        removed it
        """)

        // The command a caller copied while it worked, run now that it cannot.
        monitor = try MonitorProcess(rendering: rendering,
                                     writingTo: URL(fileURLWithPath: stage.path("late-monitor")),
                                     unbounded: true)
        _ = monitor?.waitForExit(within: 15)
        observed = monitor?.stdout ?? ""
        status = monitor?.status

        // THE MEASUREMENT. Silence is the one answer it may not give.
        #expect(!observed.isEmpty, """
        the command emitted NOT ONE BYTE and exited \(String(describing: status)). A caller \
        reading this cannot tell a dispatch that ended from a records root they got wrong from \
        a cowork that is broken — and silence from a watch reads exactly like work still in \
        progress, which is the failure this whole feature exists to prevent. \
        `MonitorDirective.run` returns 66 at `LiveMirror.swift:170` and `:172` without saying \
        anything; `observe()` at `:285` already says `monitor: records root unavailable: …` \
        before its own 66
        """)
        let first = observed.split(separator: "\n", omittingEmptySubsequences: false)
            .first.map(String.init) ?? ""
        #expect(first.hasPrefix("monitor: "), """
        the diagnostic must be on cowork's own control line, the way `records root \
        unavailable` already is — line one is the only line in this stream a reader may take \
        as cowork speaking: \(observed)
        """)
        #expect(observed.contains(monitorToken(for: identifier)), """
        it must name WHICH token could not be resolved, or a caller holding several copied \
        commands cannot tell which one died: \(observed)
        """)
        #expect(observed.contains(records.path), """
        and WHICH records root it looked in, because a root the caller got wrong and a \
        dispatch that has ended are the two things this line has to tell apart: \(observed)
        """)
        #expect(status == 66, """
        a token that resolves to nothing is a records fault and exits 66, the same as an \
        identifier naming no record — never a code that could read as an ending: \
        \(String(describing: status))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end monitor.a_command_that_cannot_watch_says_so_rather_than_exiting_in_silence
}
