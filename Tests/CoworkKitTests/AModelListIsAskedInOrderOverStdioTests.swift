@testable import CoworkKit
import Foundation
import Testing

/// A program that holds a JSON-RPC conversation is asked properly, in order,
/// and read strictly.
///
/// This is the source that answers the half of the question no printed listing
/// on this machine answers: WHICH EFFORTS each model accepts. So it must be the
/// stricter of the two — an identifier or an effort cowork invents here is one
/// an agent will paste into a dispatch.
///
/// Three facts about the wire, all measured 2026-09-03 against a real program:
/// replies carry `id` and `result` and NO `jsonrpc` member, so demanding one
/// would refuse every real answer; notifications with no id interleave, so a
/// reply is found by its id and never by its position; and the program exits
/// when its stdin closes, so cowork holds that pipe open until it has what it
/// asked for.
@Suite
final class AModelListIsAskedInOrderOverStdioTests {

    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-jsonrpc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A class rather than a struct so this exists: every fixture is a real
    /// file at a real path, and a suite that left one behind per test per run
    /// would fill somebody's temporary directory with dead shell scripts.
    deinit { try? FileManager.default.removeItem(at: directory) }

    /// A fake program, in the fixture style the resume worker already uses: a
    /// real script at a real path, run by the real spawn seam. Nothing here is
    /// a mock of the process — only of the program.
    private func program(_ body: String) throws -> String {
        let path = directory.appendingPathComponent("program-\(UUID().uuidString)")
        try ("#!/bin/sh\n" + body + "\n").write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: path.path)
        return path.path
    }

    /// A minute, not ten seconds, and the number is about THIS MACHINE rather
    /// than about cowork: every test here spawns a real process, the suite runs
    /// them in parallel with a hundred and forty others, and a fixture that
    /// answers in milliseconds unloaded can take seconds under that. A test
    /// asserting what came back is not measuring the bound — the ones that ARE
    /// pass their own short value — so a generous default here removes a
    /// failure that would be reporting the machine's load as a defect.
    private func asked(_ body: String, bytes: Int = ModelsBound.outputBytes,
                       within wait: Duration = .seconds(60)) async throws
        -> ProgramModels.Answer
    {
        await ProgramModels.asked(
            ModelsSelection(source: .stdioJSONRPCModelList, arguments: []),
            running: try program(body), bytes: bytes, within: wait)
    }

    /// The handshake half every well-behaved fixture below shares: refuse to go
    /// on unless `initialize` really was the first thing cowork said.
    private static let handshake = """
        IFS= read -r first || exit 5
        case "$first" in *'"method":"initialize"'*) ;; *) exit 3 ;; esac
        printf '%s\\n' '{"id":0,"result":{"userAgent":"fake"}}'
        """

    /// …and the question half, refusing to answer anything but the listing.
    private static func answering(_ result: String) -> String {
        """
        \(handshake)
        IFS= read -r second || exit 6
        case "$second" in *'"method":"model/list"'*) ;; *) exit 4 ;; esac
        printf '%s\\n' '{"id":1,"result":\(result)}'
        """
    }

    // MARK: The answer this source exists for

    @Test func `every model comes back with the efforts its program said it takes`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[\
            {"id":"pine-5.6","isDefault":true,"defaultReasoningEffort":"low",\
            "supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"high"},\
            {"reasoningEffort":"ultra"}]},\
            {"id":"pine-5.5","defaultReasoningEffort":"medium",\
            "supportedReasoningEfforts":[{"reasoningEffort":"medium"}]}]}
            """))
        #expect(answer == .catalogue([
            ListedModel(id: "pine-5.6", efforts: ["low", "high", "ultra"], defaultEffort: "low"),
            ListedModel(id: "pine-5.5", efforts: ["medium"], defaultEffort: "medium"),
        ], defaultModel: "pine-5.6"), """
        the efforts are the half of the question no printed listing answers, and they arrive \
        in the order the program gave them: \(answer)
        """)
    }

    @Test func `a model whose program said nothing about efforts is given none`() async throws {
        // Never a plausible set conjured beside a declared one. That guess is
        // exactly what has an agent dispatching `xhigh` at a model whose
        // program wants `max`.
        let answer = try await asked(Self.answering(#"{"data":[{"id":"pine-5"}]}"#))
        #expect(answer == .catalogue([ListedModel(id: "pine-5")], defaultModel: nil), "\(answer)")
    }

    @Test func `an empty listing is a real answer rather than a failure`() async throws {
        let answer = try await asked(Self.answering(#"{"data":[]}"#))
        #expect(answer == .catalogue([], defaultModel: nil), "\(answer)")
    }

    @Test func `the first model claiming to be the default is the one named`() async throws {
        // A reply naming two defaults is contradictory, and refusing the whole
        // listing over it would take away identifiers that are perfectly good —
        // the contradiction puts no hole in the list.
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"a","isDefault":true},{"id":"b","isDefault":true}]}
            """))
        #expect(answer == .catalogue([ListedModel(id: "a"), ListedModel(id: "b")],
                                     defaultModel: "a"), "\(answer)")
    }

    // MARK: The order is the protocol

    @Test func `the handshake happens before the question, and the program can prove it`() async throws {
        let log = directory.appendingPathComponent("heard-\(UUID().uuidString)").path
        let answer = try await asked("""
            IFS= read -r first
            printf '%s\\n' "$first" >> \(log)
            printf '%s\\n' '{"id":0,"result":{}}'
            IFS= read -r second
            printf '%s\\n' "$second" >> \(log)
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5"}]}}'
            """)
        #expect(answer == .catalogue([ListedModel(id: "pine-5")], defaultModel: nil), "\(answer)")

        let heard = try String(contentsOfFile: log, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        #expect(heard.count == 2, "\(heard)")
        #expect(heard.first?.contains(#""method":"initialize""#) == true, """
        the first thing cowork said was not the handshake: \(heard)
        """)
        #expect(heard.last?.contains(#""method":"model/list""#) == true, """
        the question did not come second: \(heard)
        """)
    }

    @Test func `a program that never completes the handshake is never asked the question`() async throws {
        // It answers `model/list` perfectly well — and is never sent one,
        // because cowork waits for the handshake it opened with. A build that
        // posted both frames at once would pass this by accident; a build that
        // asked straight out would get the listing and be wrong.
        let log = directory.appendingPathComponent("asked-\(UUID().uuidString)").path
        let answer = try await asked("""
            IFS= read -r first
            printf '%s\\n' "$first" >> \(log)
            IFS= read -r second
            printf '%s\\n' "$second" >> \(log)
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5"}]}}'
            sleep 30
            """, within: .milliseconds(500))
        #expect(answer == .fault(.timeout, detail: nil), """
        a program that never answered the handshake was nonetheless treated as one that \
        had: \(answer)
        """)
        let heard = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        #expect(!heard.contains("model/list"), """
        the question went out before the handshake was answered: \(heard)
        """)
    }

    @Test func `cowork holds the program's input open until it has its answer`() async throws {
        // Measured on a real program: it exits when stdin closes, WITHOUT
        // finishing what it was asked. A build that closed the write end after
        // sending would get nothing back from it and report `no_answer`.
        let answer = try await asked("""
            \(Self.handshake)
            IFS= read -r second || exit 7
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5"}]}}'
            """)
        #expect(answer == .catalogue([ListedModel(id: "pine-5")], defaultModel: nil), """
        the program was told there was nothing more to read before it had answered: \(answer)
        """)
    }

    @Test func `a notification between the replies is skipped and not mistaken for one`() async throws {
        let answer = try await asked("""
            \(Self.handshake)
            printf '%s\\n' '{"method":"status/changed","params":{"status":"disabled"}}'
            IFS= read -r second || exit 6
            printf '%s\\n' '{"method":"other/thing","params":{}}'
            printf '%s\\n' '{"id":9,"result":{"data":[{"id":"WRONG"}]}}'
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5"}]}}'
            """)
        #expect(answer == .catalogue([ListedModel(id: "pine-5")], defaultModel: nil), """
        a reply is found by its id, never by its position: \(answer)
        """)
    }

    @Test func `a reply carrying no version member is still a reply`() async throws {
        // Measured: real replies carry `id` and `result` and nothing else at
        // the top level. Demanding `jsonrpc` would refuse every one of them.
        let answer = try await asked(Self.answering(#"{"data":[{"id":"pine-5"}]}"#))
        if case let .catalogue(models, _) = answer {
            #expect(models.map(\.id) == ["pine-5"])
        } else {
            Issue.record("\(answer)")
        }
    }

    // MARK: Answers that are not listings

    @Test func `a reply that is an error is not an answer`() async throws {
        let answer = try await asked("""
            \(Self.handshake)
            IFS= read -r second || exit 6
            printf '%s\\n' '{"id":1,"error":{"code":-32601,"message":"no such method"}}'
            """)
        #expect(answer == .fault(.noAnswer, detail: "error"), "\(answer)")
    }

    @Test func `a handshake the program refuses stops the conversation there`() async throws {
        let answer = try await asked("""
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":0,"error":{"code":-32600,"message":"no"}}'
            sleep 30
            """, within: .seconds(5))
        #expect(answer == .fault(.noAnswer, detail: "handshake_refused"), "\(answer)")
    }

    @Test func `a reply with no result is not a listing`() async throws {
        let answer = try await asked("""
            \(Self.handshake)
            IFS= read -r second || exit 6
            printf '%s\\n' '{"id":1,"nonsense":true}'
            """)
        #expect(answer == .fault(.malformedBody, detail: "no_result"), "\(answer)")
    }

    @Test func `a result with no data member is not a listing`() async throws {
        let answer = try await asked(Self.answering(#"{"models":["pine-5"]}"#))
        #expect(answer == .fault(.malformedBody, detail: "no_data"), "\(answer)")
    }

    @Test func `one member with no usable identifier fails the whole listing`() async throws {
        // A list with a hole in it, rendered as a catalogue, is a caller told a
        // model does not exist when the program says it does.
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5"},{"displayName":"nameless"},{"id":"pine-4"}]}
            """))
        #expect(answer == .fault(.malformedBody, detail: "model"), "\(answer)")
    }

    @Test func `an empty identifier is no identifier`() async throws {
        let answer = try await asked(Self.answering(#"{"data":[{"id":""}]}"#))
        #expect(answer == .fault(.malformedBody, detail: "model"), "\(answer)")
    }

    @Test func `an effort entry cowork cannot read fails the whole listing`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5","supportedReasoningEfforts":[{"effort":"low"}]}]}
            """))
        #expect(answer == .fault(.malformedBody, detail: "effort"), "\(answer)")
    }

    @Test func `efforts that are not a list are not efforts`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5","supportedReasoningEfforts":"low,high"}]}
            """))
        #expect(answer == .fault(.malformedBody, detail: "efforts"), "\(answer)")
    }

    @Test func `a cursor means the program says there is more, and a page is not a catalogue`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5"}],"nextCursor":"abc"}
            """))
        #expect(answer == .fault(.incompleteListing, detail: nil), "\(answer)")
    }

    @Test func `a null cursor is no cursor`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5"}],"nextCursor":null}
            """))
        #expect(answer == .catalogue([ListedModel(id: "pine-5")], defaultModel: nil), "\(answer)")
    }

    @Test func `a cursor cowork cannot read is not read as absent`() async throws {
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5"}],"nextCursor":7}
            """))
        #expect(answer == .fault(.malformedBody, detail: "cursor"), "\(answer)")
    }

    @Test func `a repeated key is refused before it can decide the reading`() async throws {
        // Foundation keeps the LAST of a repeated key, so this would otherwise
        // read as complete while the reply itself says it is not.
        let answer = try await asked(Self.answering("""
            {"data":[{"id":"pine-5"}],"nextCursor":"more","nextCursor":null}
            """))
        #expect(answer == .fault(.malformedBody, detail: "duplicate_key"), "\(answer)")
    }

    // MARK: Conversations that stop

    @Test func `a program that never answers is stopped by cowork's bound`() async throws {
        let clock = ContinuousClock()
        let started = clock.now
        let answer = try await asked("sleep 30", within: .milliseconds(300))
        #expect(answer == .fault(.timeout, detail: nil), "\(answer)")
        #expect(clock.now < started.advanced(by: .seconds(10)))
    }

    @Test func `a program that answers a different id has not answered`() async throws {
        let answer = try await asked("""
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":7,"result":{}}'
            """)
        #expect(answer == .fault(.noAnswer, detail: "closed:exit:0"), """
        an id nobody asked for was accepted as the handshake's reply: \(answer)
        """)
    }

    @Test func `a reply cowork cannot parse is a reply cowork never received`() async throws {
        // Matching is BY ID, and an unreadable line has no readable id — so
        // this is honestly indistinguishable from silence, and is said to be.
        let answer = try await asked("""
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":0,"result":'
            """)
        #expect(answer == .fault(.noAnswer, detail: "closed:exit:0"), "\(answer)")
    }

    @Test func `a channel that closes mid-reply is not waited out to the bound`() async throws {
        // THE WORD IS THE PROOF, not a stopwatch. Reaching the bound produces
        // `timeout`; observing the close produces `no_answer` with the ending
        // beside it. A build that sat out its twenty seconds could not answer
        // with this word, and a clock here would only measure the machine.
        let answer = try await asked("""
            \(Self.handshake)
            IFS= read -r second || exit 6
            printf '%s' '{"id":1,"result":{"data":[{"id":"pine'
            """, within: .seconds(20))
        #expect(answer == .fault(.noAnswer, detail: "closed:exit:0"), """
        cowork knew the channel had closed and reported its bound instead: \(answer)
        """)
    }

    @Test func `a program that says more than the bound is stopped, and that is cowork's stop`() async throws {
        let answer = try await asked("""
            IFS= read -r first || exit 5
            for n in $(seq 1 500); do printf '%s\\n' '{"method":"noise","params":{"n":"xxxxxxxxxx"}}'; done
            printf '%s\\n' '{"id":0,"result":{}}'
            sleep 30
            """, bytes: 512, within: .seconds(5))
        #expect(answer == .fault(.responseTooLarge, detail: nil), "\(answer)")
    }

    @Test func `a program that is not there was never started`() async {
        let answer = await ProgramModels.asked(
            ModelsSelection(source: .stdioJSONRPCModelList, arguments: []),
            running: "/usr/bin/cowork-no-such-program")
        #expect(answer == .fault(.notStarted, detail: "absent"), "\(answer)")
    }
}
