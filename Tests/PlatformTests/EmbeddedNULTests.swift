import Darwin
import Foundation
import Testing

import Platform

/// What happens to a caller's string on its way into a child, when that string contains
/// a byte C cannot carry.
///
/// `withNullTerminated` builds argv and envp with `strdup`, and `strdup` stops at the
/// first NUL. Every string this primitive is handed therefore crosses into the child
/// truncated rather than refused, and nothing anywhere tells the caller that the thing
/// that ran is not the thing they named. Measured on this primitive:
///
///   - The executable path. `"<the real path>\0/ignored-suffix"` was **accepted, and
///     the truncated prefix was executed** — a caller naming a path that does not exist
///     ran the one that does. This is the sharp end of the defect and it is the one
///     nobody had noticed: everywhere else a NUL changes an argument, here it chooses
///     *which program runs*.
///   - Arguments. `"before\0after"`, twelve bytes at the call site, reached the child as
///     `"before"`, six.
///   - Environment values. `"a\0b"` arrives as `a`.
///   - Environment keys. A key with a NUL in it arrives as a bare `environ` entry with
///     no `=` at all, which is not a well-formed entry in any sense.
///
/// Ledger I14 — *an embedded NUL in an argv task is refused, not truncated* — and row
/// `dispatch.start.a_hostile_task_is_one_argument_and_never_a_command` already require
/// refusal for the argument case by name. The three other positions come from the same
/// single line of code and were never written down, because nobody had looked past
/// argv.
///
/// **The behaviour pinned here is refusal, and refusal before any process exists.** Not
/// sanitising and not escaping: cowork's whole job is running work on behalf of callers
/// it does not control, and there is no honest way to guess which half of a caller's
/// string they meant. Truncating picks the first half; rejecting the NUL and joining
/// picks a string nobody wrote. A caller who names an executable that cannot be
/// expressed must be told so, in the same way and for the same reason that a
/// declaration naming a standard stream twice is told so rather than resolved.
///
/// **"Before any process exists" is checked here, not assumed.** A version that spawns
/// and then throws satisfies every `#expect(throws:)` ever written while leaking a live
/// process per call, and the rest of this target could not tell the difference. Two
/// independent detectors say otherwise, and both are calibrated in
/// `InstrumentCalibrationTests`:
///
///   1. **The child table.** Every attempt runs an instrument copied under a name
///      nothing else in this process ever executes, and the moment `spawn` returns the
///      kernel is asked which of this process's children are running that image. A
///      process made and abandoned is in that answer whether it is running or already a
///      zombie, and no sibling suite can put anything into it. This is the primary
///      proof and it is free of races: `posix_spawn` has produced the pid before it
///      returns.
///   2. **The report channel.** Every attempt declares a report pipe as descriptor 3
///      and tells the instrument to write to it. A child that ran at all wrote a report
///      naming its own pid, so a child that ran and then died before the census — which
///      the census could not have attributed — is still caught here.
///
/// Serialised, because every test reads a census of this process's children and reaps
/// what it finds, and two of them doing that at once would each be clearing up after
/// the other.
@Suite("a string with an embedded NUL is refused before any process exists", .serialized)
struct EmbeddedNULTests {
    /// How long a would-be child is given to prove it exists by writing its report.
    ///
    /// Only spent on the clean path, where the wait is the whole of the observation:
    /// concluding silence means having waited for a noise. `InstrumentCalibrationTests`
    /// reads a real child's report on exactly this budget, starting at exactly this
    /// moment, so a budget too short to hear one is a red there rather than a false
    /// green here.
    static let reportBudget: Double = 0.5

    // MARK: The executable path

    // The one position where a NUL does not corrupt what the program is told — it
    // corrupts which program is told. Measured: the spawn was accepted and the process
    // that started was the one named by the bytes before the NUL.
    //
    // The two cases are the two ways the truncated prefix stays runnable. A NUL with a
    // path fragment after it is the measured case and the dangerous one, because the
    // whole string names nothing while its prefix names something. A bare trailing NUL
    // is the same defect with a harmless outcome, and it is here because the caller
    // still handed over a string this primitive cannot express, and a rule that only
    // refuses the strings that happen to be dangerous is a rule somebody has to be
    // right about every time.
    //
    // A *leading* NUL is deliberately not among them. The truncated path is then the
    // empty string, `posix_spawn` refuses it with ENOENT, and the call already throws —
    // for a reason that has nothing to do with the NUL. A case that is green against
    // the defect is not a case, and adding it would put a passing row next to the
    // failing ones with no way to read which was which.

    @Test("an executable path with an embedded NUL is refused, and no program runs",
          arguments: [
            HostileText("/ignored-suffix", "a path fragment after the NUL, so the whole string names nothing"),
            HostileText("", "nothing after the NUL at all"),
          ])
    func anExecutablePathWithAnEmbeddedNULIsRefused(afterTheNUL: HostileText) throws {
        let witness = try ChildFixture.attributableCopy()
        let named = witness.path + "\u{0}" + afterTheNUL.text

        let outcome = try attempting(witness,
                                     executable: named,
                                     arguments: ["3", "hold"],
                                     environment: [:])

        #expect(outcome.refusal != nil,
                """
                the spawn accepted an executable path containing a NUL. The caller named \
                \(named.utf8.count) bytes and the kernel was given the \(witness.path.utf8.count) \
                before the NUL, so a caller who named a path that does not exist ran the one \
                that does. Every other string here can only change what a program is told; \
                this one chooses the program.
                """)
        expectNoProcessWasMade(outcome, "an executable path containing a NUL")
    }

    // MARK: Arguments

    // Ledger I14, and the position the ledger already names. The other three below come
    // from the same `strdup` and were never written down.
    //
    // Four placements, because the truncation is not one behaviour. A NUL in the middle
    // silently drops a tail the caller wrote; a NUL at the end changes nothing anybody
    // can see and is a refusal on principle; a NUL at the start and an argument that is
    // *only* a NUL both arrive as the empty string, which is a perfectly legal argument
    // and therefore the case a reader is most likely to mistake for correct behaviour.

    @Test("an argument with an embedded NUL is refused, and no program runs",
          arguments: [
            HostileText("before\u{0}after", "a NUL in the middle of the text"),
            HostileText("trailing\u{0}", "a NUL at the end of the text"),
            HostileText("\u{0}leading", "a NUL before all of the text"),
            HostileText("\u{0}", "an argument that is nothing but a NUL"),
          ])
    func anArgumentWithAnEmbeddedNULIsRefused(hostile: HostileText) throws {
        let witness = try ChildFixture.attributableCopy()

        let outcome = try attempting(witness,
                                     executable: witness.path,
                                     arguments: ["3", "hold", hostile.text],
                                     environment: [:])

        #expect(outcome.refusal != nil,
                """
                the spawn accepted an argument containing a NUL: \(hostile.description). The \
                caller wrote \(hostile.text.utf8.count) bytes and the child receives the \
                \(truncated(hostile.text).utf8.count) before the NUL. Ledger I14 and row \
                dispatch.start.a_hostile_task_is_one_argument_and_never_a_command require this \
                refused by name, because a task whose text silently becomes a different task is \
                a worker that ran something nobody asked for\
                \(outcome.ran.map { " — this one saw \($0.arguments)" } ?? "").
                """)
        expectNoProcessWasMade(outcome, "an argument containing a NUL")
    }

    // MARK: Environment values

    // A value is where a credential, a workspace path or a model name lives, and a
    // truncated one is the same defect wearing a quieter costume: the worker starts, and
    // it starts pointed at half of somewhere.

    @Test("an environment value with an embedded NUL is refused, and no program runs",
          arguments: [
            HostileText("a\u{0}b", "a NUL in the middle of the value"),
            HostileText("\u{0}", "a value that is nothing but a NUL"),
          ])
    func anEnvironmentValueWithAnEmbeddedNULIsRefused(hostile: HostileText) throws {
        let witness = try ChildFixture.attributableCopy()

        let outcome = try attempting(witness,
                                     executable: witness.path,
                                     arguments: ["3", "hold"],
                                     environment: ["COWORK_TEST_MARKER": hostile.text])

        #expect(outcome.refusal != nil,
                """
                the spawn accepted an environment value containing a NUL: \
                \(hostile.description). COWORK_TEST_MARKER was declared with \
                \(hostile.text.utf8.count) bytes and the child sees the \
                \(truncated(hostile.text).utf8.count) before the NUL\
                \(outcome.ran.map { " — this one saw \($0.environment.sorted())" } ?? "").
                """)
        expectNoProcessWasMade(outcome, "an environment value containing a NUL")
    }

    // MARK: Environment keys

    // The worst-formed of the four. A key with a NUL in it loses the `=` along with
    // everything after it, so what reaches `environ` is a bare word — not a variable
    // with the wrong value, but an entry no environment parser has a rule for. Anything
    // reading that environment is then guessing, and the caller is not told they made
    // it happen.

    @Test("an environment key with an embedded NUL is refused, and no program runs",
          arguments: [
            HostileText("COWORK\u{0}MARKER", "a NUL in the middle of the key"),
            HostileText("\u{0}COWORK_TEST_MARKER", "a NUL before all of the key"),
          ])
    func anEnvironmentKeyWithAnEmbeddedNULIsRefused(hostile: HostileText) throws {
        let witness = try ChildFixture.attributableCopy()

        let outcome = try attempting(witness,
                                     executable: witness.path,
                                     arguments: ["3", "hold"],
                                     environment: [hostile.text: "present"])

        #expect(outcome.refusal != nil,
                """
                the spawn accepted an environment key containing a NUL: \(hostile.description). \
                The NUL takes the `=` and the value with it, so what reaches the child's \
                `environ` is the bare text '\(truncated(hostile.text))' and not a variable at \
                all\(outcome.ran.map { " — this one saw \($0.environment.sorted())" } ?? "").
                """)
        expectNoProcessWasMade(outcome, "an environment key containing a NUL")
    }

    // MARK: Making the attempt, and looking for what it left behind

    /// Everything the parent can still see after one spawn that should have been
    /// refused.
    private struct Attempt {
        let refusal: Error?
        /// Processes in this process's child table running the uniquely-named witness.
        let leaked: [pid_t]
        /// The report a child wrote, if one ran at all.
        let ran: ChildReport?
    }

    /// One spawn that must be refused, and both readings of whether it was refused in
    /// time.
    ///
    /// The refusal is caught rather than asserted with `#expect(throws:)` because the
    /// branch that matters is the one where nothing is thrown: that branch leaves a live
    /// child, and a test that cannot name it cannot kill it either.
    private func attempting(_ witness: ChildFixture.AttributableInstrument,
                            executable: String,
                            arguments: [String],
                            environment: [String: String]) throws -> Attempt {
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        // The census must start empty, and it must start empty for a reason: this image
        // was copied a moment ago under a name nothing has ever run. Anything already
        // answering to it means the census is answering about some other process, and
        // everything read from it afterwards is about that process instead.
        #expect(try childProcesses(runningImageNamed: witness.name).isEmpty,
                """
                a process is already running an image this test only just created. The census \
                is then not answering about this call, and neither is anything below it.
                """)

        var started: ChildProcess?
        var refusal: Error?
        do {
            started = try ChildProcess.spawn(
                executable: executable,
                arguments: arguments,
                environment: environment,
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: report.writeEnd]))
        } catch {
            refusal = error
        }

        // Read the instant the call returns. `posix_spawn` has produced the pid before
        // it returns, so a process created and then abandoned is in this answer, and no
        // amount of scheduling luck can move it out of one.
        let leaked = try childProcesses(runningImageNamed: witness.name)
        let ran = try? readReport(from: report.readEnd, within: Self.reportBudget)

        for identifier in leaked { killAndReap(identifier) }
        // Only if the census did not already have it. Reaping one pid twice is how a
        // test starts waiting on whatever the kernel re-issued that number to.
        if let started, !leaked.contains(started.processIdentifier) {
            killAndReap(started.processIdentifier)
        }
        return Attempt(refusal: refusal, leaked: leaked, ran: ran)
    }

    /// The half of the contract that is about the process table rather than the throw.
    private func expectNoProcessWasMade(_ outcome: Attempt, _ subject: String) {
        #expect(outcome.leaked.isEmpty,
                """
                \(subject) left \(outcome.leaked.count) process(es) — \(outcome.leaked) — in \
                this process's child table, running an image only this case ever executes. \
                Refusing after the spawn is not refusing: the caller is told no and a worker \
                nobody can see is already running.
                """)
        #expect(outcome.ran == nil,
                """
                \(subject) produced a child that ran far enough to write a report: pid \
                \(outcome.ran.map { "\($0.processIdentifier)" } ?? "?"), argv \
                \(outcome.ran?.arguments ?? []). The declaration must be refused before any \
                process exists, not unwound after one does.
                """)
    }

    /// What `strdup` makes of a string with a NUL in it, which is the whole of the
    /// defect in one line.
    private func truncated(_ text: String) -> String {
        String(text.prefix { $0 != "\u{0}" })
    }
}

/// A piece of caller-supplied text and the plain-English name for where its NUL sits.
///
/// The name is the point. A NUL prints as nothing at all, so four cases would otherwise
/// appear in the test report as `before`, `trailing`, `leading` and the empty string,
/// and a reader looking at one red row could not tell which placement produced it.
struct HostileText: Sendable, CustomStringConvertible {
    let text: String
    let description: String

    init(_ text: String, _ description: String) {
        self.text = text
        self.description = description
    }
}
