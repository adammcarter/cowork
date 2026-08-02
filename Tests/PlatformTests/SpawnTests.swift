import Darwin
import Foundation
import Testing

import Platform

/// The one primitive that starts a child process, and the three defects it exists to
/// make unrepresentable.
///
/// The build being replaced had three `posix_spawn` sites that had drifted apart, and
/// its three worst defects lived in that drift. Each one is a test here, phrased as
/// the thing a user could observe rather than as the flag that was missing:
///
///   - Ledger A3. A site without `POSIX_SPAWN_CLOEXEC_DEFAULT` handed a child every
///     descriptor the parent held. Measured: a worker born with descriptors 0–13,
///     four of them named and 12 of them another dispatch's shutdown pipe. When
///     cowork released that dispatch, its keeper never saw EOF and outlived the
///     cowork that owned it.
///   - The whitelist's own trap. `CLOEXEC_DEFAULT` closes everything not explicitly
///     named, and that includes 0, 1 and 2. Adding the flag without re-adding stdio
///     trades an orphan for a worker that loses stderr to EBADF and never says so.
///   - Ledger A10. No site set a signal mask. libdispatch's pool blocks SIGTERM,
///     Swift concurrency runs on that pool, cowork's handlers are `async` — so every
///     worker was born unable to hear SIGTERM. The grace window always elapsed
///     unheard, the SIGKILL performed every termination, and cowork reported a
///     graceful shutdown it had never once performed.
///
/// Two more were found by adversarial verification of the primitive that replaced
/// them, and each is the same guarantee failing by a route the tests above do not
/// pass through:
///
///   - Ledger A10's second door. An empty mask is not enough. `exec` carries an
///     *ignored* disposition through untouched, and a Swift server must ignore
///     SIGTERM before it can handle it — so cowork's own graceful-shutdown code was
///     handing every worker the same deafness by a different mechanism. Measured on
///     this primitive: mask empty as promised, SIGTERM `SIG_IGN`, the polite signal
///     ignored, the SIGKILL performing the termination.
///   - The promise that only held one way. `additional` was applied after the stream
///     parameters, so `additional[2]` silently overrode `standardError: .closed` and
///     the child held a stderr its declaration said it did not have.
///
/// Serving `dispatch.start.the_child_inherits_exactly_the_handles_it_was_given`.
///
/// **On the shape of the API these tests pin.** The descriptor set is exact and the
/// three standard streams are named separately and without defaults, so a caller
/// cannot construct a spawn without having said what happens to 0, 1 and 2. That is
/// the difference between fixing the whitelist trap and making it unrepresentable: a
/// bare dictionary would let the next caller omit stderr in silence.
///
/// Serialised because several tests reason about descriptors and about which
/// children are alive, and a sibling test spawning underneath them makes a failure
/// hard to read.
@Suite("a spawned child is born holding exactly what it was given", .serialized)
struct SpawnTests {
    // MARK: The exact set

    @Test("a child holds exactly the descriptors it was declared and nothing else")
    func theChildHoldsExactlyTheDeclaredDescriptors() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe(), input = try RawPipe(), output = try RawPipe()
        let errors = try RawPipe(), spare = try RawPipe()
        defer { for pipe in [report, input, output, errors, spare] { pipe.closeBothEnds() } }

        // Every one of these pipes has a second end the parent is still holding while
        // the spawn happens, and none of them is declared. Ten undeclared descriptors
        // in the parent at the moment of the spawn is the whole point: with the flag
        // missing they all travel, and the equality below names them.
        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "hold"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .inherit(input.readEnd),
                standardOutput: .inherit(output.writeEnd),
                standardError: .inherit(errors.writeEnd),
                additional: [3: report.writeEnd, 7: spare.writeEnd]))
        defer { killAndReap(child.processIdentifier) }

        let observed = try readReport(from: report.readEnd)

        #expect(observed.openDescriptors == [0, 1, 2, 3, 7],
                """
                the child was born holding \(observed.openDescriptors.sorted()) where exactly \
                [0, 1, 2, 3, 7] were declared. Ledger A3: anything extra here is a handle \
                belonging to somebody else, and the descriptor cowork most often had spare \
                was another dispatch's shutdown pipe.
                """)
        #expect(observed.descriptors[7] == (try identity(of: spare.writeEnd)),
                "child descriptor 7 must be the handle declared for it, not whatever number 7 was in the parent")
        #expect(isAlive(child.processIdentifier),
                """
                the child was gone before the parent could look. Nothing above is evidence \
                if the child released its handles by dying — that is exactly how the previous \
                build's descriptor suite passed against a build that orphaned processes.
                """)
    }

    @Test("each declared child number gets its own handle even when the declarations swap two numbers")
    func aSwappedDeclarationDoesNotClobberEitherHandle() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe(), first = try RawPipe(), second = try RawPipe()
        defer { for pipe in [report, first, second] { pipe.closeBothEnds() } }

        // The declaration asks for each pipe to arrive at the number the *other* one
        // currently occupies in the parent. Applied naively in order, the first dup2
        // destroys the source of the second and the child receives one handle twice.
        // Nothing about the caller's request is unusual; it is only unusual to the
        // implementation.
        let here = first.writeEnd, there = second.writeEnd
        let reportNumber = [3, 4, 5].first { $0 != here && $0 != there }!
        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["\(reportNumber)", "hold"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .closed,
                standardOutput: .closed,
                standardError: .closed,
                additional: [reportNumber: report.writeEnd, here: there, there: here]))
        defer { killAndReap(child.processIdentifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.openDescriptors == [reportNumber, here, there],
                "the child holds \(observed.openDescriptors.sorted()), not the three numbers declared")
        #expect(observed.descriptors[here] == (try identity(of: there)),
                "child descriptor \(here) must be the handle the parent holds at \(there)")
        #expect(observed.descriptors[there] == (try identity(of: here)),
                "child descriptor \(there) must be the handle the parent holds at \(here)")
    }

    // MARK: The whitelist's own trap

    @Test("the declared standard streams survive the whitelist and are usable in the child")
    func theDeclaredStandardStreamsSurviveTheWhitelist() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe(), input = try RawPipe(), output = try RawPipe(), errors = try RawPipe()
        defer { for pipe in [report, input, output, errors] { pipe.closeBothEnds() } }

        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "stdio"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .inherit(input.readEnd),
                standardOutput: .inherit(output.writeEnd),
                standardError: .inherit(errors.writeEnd),
                additional: [3: report.writeEnd]))
        defer { killAndReap(child.processIdentifier) }

        let payload = "the task text"
        _ = payload.withCString { write(input.writeEnd, $0, strlen($0)) }
        input.closeWriteEnd()

        let observed = try readReport(from: report.readEnd)
        output.closeWriteEnd()
        errors.closeWriteEnd()

        // Asked of the child rather than inferred from the parent's pipes, because
        // "no output arrived" and "the write failed with EBADF" look identical from
        // this end, and only one of them is the defect.
        let toStandardOutput = try #require(observed.probes["stdout"])
        let toStandardError = try #require(observed.probes["stderr"])
        let fromStandardInput = try #require(observed.probes["stdin"])
        #expect(toStandardOutput.result > 0 && toStandardOutput.errorNumber == 0,
                "the child's write to stdout returned \(toStandardOutput)")
        #expect(toStandardError.result > 0 && toStandardError.errorNumber == 0,
                """
                the child's write to stderr returned \(toStandardError). \
                CLOEXEC_DEFAULT closes every descriptor that is not named, including the \
                standard streams: adding the flag without re-declaring 0, 1 and 2 trades an \
                orphaned process for a worker that silently loses its diagnostics to EBADF.
                """)
        #expect(fromStandardInput.result == payload.utf8.count,
                "the child read \(fromStandardInput.result) bytes of a \(payload.utf8.count)-byte task")

        #expect(try readToEndOfFile(output.readEnd) == "out:\(payload)\n")
        #expect(try readToEndOfFile(errors.readEnd) == "err:\(payload)\n")
    }

    @Test("a stream the caller declared closed is genuinely absent in the child")
    func aStreamDeclaredClosedIsAbsentInTheChild() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe(), input = try RawPipe(), output = try RawPipe()
        defer { for pipe in [report, input, output] { pipe.closeBothEnds() } }

        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "stdio"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .inherit(input.readEnd),
                standardOutput: .inherit(output.writeEnd),
                standardError: .closed,
                additional: [3: report.writeEnd]))
        defer { killAndReap(child.processIdentifier) }
        input.closeWriteEnd()

        let observed = try readReport(from: report.readEnd)
        #expect(!observed.openDescriptors.contains(2),
                "descriptor 2 was declared closed and the child holds it anyway")
        #expect(observed.openDescriptors == [0, 1, 3],
                "the child holds \(observed.openDescriptors.sorted())")

        let toStandardError = try #require(observed.probes["stderr"])
        #expect(toStandardError.result == -1 && toStandardError.errorNumber == EBADF,
                "writing to a closed stderr should be EBADF; the child saw \(toStandardError)")

        // The guard that keeps the two assertions above honest: a spawn that failed
        // outright, or a child that never started, also has no descriptor 2.
        let toStandardOutput = try #require(observed.probes["stdout"])
        #expect(toStandardOutput.result > 0,
                "stdout was declared and must still work; closing one stream closes one stream")
    }

    // MARK: Two statements about one number

    // The type's promise only held in one direction, and a promise that holds in one
    // direction is not the promise it was written to make.
    //
    // `InheritedDescriptors` names the three standard streams separately and gives
    // none of them a default so that a caller who wants no stderr has to write the
    // word `closed`. But `declared` folds `additional` in *after* the streams, so
    // `additional[2]` quietly wins over `standardError: .closed`. Measured: the child
    // holds descriptor 2 and writes to it successfully, under a declaration whose
    // call site says in as many words that it should not have one.
    //
    // **The behaviour pinned here is refusal, not precedence**, and the reason is the
    // reason the three parameters exist at all. Silent precedence — in either
    // direction — reintroduces the trap the type was built to make unrepresentable: a
    // declaration that reads one way at the call site and behaves another. Letting
    // `additional` win is the measured defect. Letting `.closed` win only moves it:
    // a caller assembling `additional` programmatically would lose a stream it
    // explicitly routed and get the whitelist trap's own symptom back, a worker
    // silently missing a stream. Precedence is the right tool when one statement is a
    // default and the other an override, and here there is no default by
    // construction; there are two contradictory statements and no ground for
    // preferring either. So the declaration is refused before any process exists, and
    // the caller is told which number they described twice.
    //
    // The rule is the simple one — `additional` may not name 0, 1 or 2 — rather than
    // "may not *contradict*". A second, agreeing channel for the same number is a
    // disagreement one edit away, and the caller loses nothing: the stream parameter
    // already says everything that entry could say.

    @Test("a declaration that names a standard stream in `additional` is refused, not silently resolved",
          arguments: [CInt(0), 1, 2])
    func aSecondStatementAboutAStandardStreamIsRefused(number: CInt) throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe(), collider = try RawPipe()
        defer { for pipe in [report, collider] { pipe.closeBothEnds() } }

        var started: ChildProcess?
        var refusal: Error?
        // Caught rather than `#expect(throws:)` because the interesting branch is the
        // one where nothing is thrown: that branch leaves a live child, and a test
        // that cannot name it cannot kill it either.
        defer { if let started { killAndReap(started.processIdentifier) } }
        do {
            started = try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "hold"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: report.writeEnd, number: collider.writeEnd]))
        } catch {
            refusal = error
        }

        #expect(refusal != nil,
                """
                the spawn accepted a declaration that says two different things about \
                descriptor \(number): the stream parameter says closed and `additional` hands \
                over a handle. One of those was discarded and nothing told the caller which.
                """)

        // Only reached while the defect is present, and only to show that the
        // discarded statement is the one written at the call site.
        if started != nil, let observed = try? readReport(from: report.readEnd) {
            #expect(!observed.openDescriptors.contains(number),
                    """
                    the child holds \(observed.openDescriptors.sorted()) under a declaration \
                    that says descriptor \(number) is closed. `additional` overrode the word \
                    the caller had to write, which is the whitelist trap wearing the costume \
                    of the type that was supposed to prevent it.
                    """)
        }
    }

    // MARK: The inherited mask

    @Test("the child's signal mask is empty whatever the spawning thread had blocked")
    func theChildsSignalMaskIsEmptyWhateverTheSpawningThreadBlocked() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }
        let write = report.writeEnd

        // Blocked on this test's own thread, and checked to have taken effect, rather
        // than relying on libdispatch's pool blocking SIGTERM. The pool is why the
        // defect existed, but a test that depends on it stops testing anything the day
        // a runtime changes its mind — and stays green while it does.
        let identifier = try withEveryMaskableSignalBlockedOnThisThread { () throws -> pid_t in
            try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "exit"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: write])).processIdentifier
        }
        defer { killAndReap(identifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.blockedSignals.isEmpty,
                """
                the child was born with \(observed.blockedSignals.sorted()) blocked. Ledger A10: \
                a worker that cannot hear SIGTERM makes every grace window elapse unheard and \
                every 'graceful' termination is really the SIGKILL that followed it.
                """)
        #expect(try waitForEnding(of: identifier) == .exited(0))
    }

    @Test("a child born on a fully masked thread still dies of the polite signal")
    func aChildBornOnAFullyMaskedThreadStillDiesOfTheSignal() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }
        let write = report.writeEnd

        let identifier = try withEveryMaskableSignalBlockedOnThisThread { () throws -> pid_t in
            try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "hold"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: write])).processIdentifier
        }
        defer { killAndReap(identifier) }

        // Reading the report first means the child has reached its wait, so what
        // follows measures the signal rather than a race with exec.
        _ = try readReport(from: report.readEnd)

        #expect(kill(identifier, SIGTERM) == 0, "could not signal the child")
        let ending = try waitForEnding(of: identifier, within: 3)
        #expect(ending == .killed(by: SIGTERM),
                """
                the child ended as \(ending). An inherited mask does not stop a signal being \
                sent, it stops it being heard — which is why every termination the old build \
                called graceful was performed by the SIGKILL nobody saw.
                """)
    }

    // MARK: The inherited disposition

    // Ledger A10 has a second door, and closing the first one did not close it.
    //
    // A mask is not the only way to make a child deaf. `exec` resets a signal's
    // handler to `SIG_DFL`, but it carries `SIG_IGN` through unchanged — so a parent
    // that *ignores* a signal hands that deafness to every child it spawns, and the
    // child cannot detect it, let alone undo a choice it never made.
    //
    // This is not a contrived parent. A Swift server that wants to shut down
    // gracefully has no other way to begin:
    //
    //     signal(SIGTERM, SIG_IGN)
    //     let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    //
    // because the default action would kill it before the source ever fired. Cowork's
    // own correct shutdown code is therefore the parent every worker is born from,
    // and it hands each of them a deafness that makes the grace window elapse unheard
    // exactly as the inherited mask did. Measured on this primitive from that parent:
    // the worker's mask empty as promised, the worker's SIGTERM disposition `SIG_IGN`,
    // `kill(pid, SIGTERM)` ignored, and the SIGKILL performing the termination.
    //
    // Kept apart from the mask tests above on purpose. The same broken guarantee
    // reached by a different route needs its own name in the report, or the day the
    // mask regresses and the disposition does not, one red line has to stand for two
    // different repairs.

    @Test("the child is born ignoring nothing, whatever the parent had to ignore to hear it itself")
    func theChildIsBornIgnoringNothingWhateverTheParentIgnores() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        let identifier = try withSignalIgnoredByThisProcess(SIGTERM) {
            try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "exit"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: report.writeEnd])).processIdentifier
        }
        defer { killAndReap(identifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(!observed.ignoredSignals.contains(SIGTERM),
                """
                the child was born with SIGTERM set to SIG_IGN because the parent had it set \
                to SIG_IGN. Ledger A10 by its second door: the mask is empty and the worker is \
                deaf anyway, so every grace window still elapses unheard and the SIGKILL still \
                performs the termination.
                """)
        #expect(observed.ignoredSignals.isEmpty,
                """
                the child was born ignoring \(observed.ignoredSignals.sorted()). A worker \
                inherits its parent's dispositions the way it used to inherit its parent's \
                descriptors: whatever the supervisor happened to be holding at the moment it \
                spawned. Only what was declared should cross.
                """)
        #expect(observed.blockedSignals.isEmpty,
                """
                the child's mask is not empty either, so nothing above isolates the \
                disposition — a blocked SIGTERM is unheard for the other reason entirely.
                """)
        #expect(try waitForEnding(of: identifier) == .exited(0))
    }

    @Test("a child born to a parent that ignores the polite signal still dies of it")
    func aChildBornToAParentThatIgnoresTheSignalStillDiesOfIt() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        let identifier = try withSignalIgnoredByThisProcess(SIGTERM) {
            try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "hold"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed, standardOutput: .closed, standardError: .closed,
                    additional: [3: report.writeEnd])).processIdentifier
        }
        defer { killAndReap(identifier) }

        // Reading the report first means the child has reached its wait, so what
        // follows measures the signal rather than a race with exec.
        _ = try readReport(from: report.readEnd)

        #expect(kill(identifier, SIGTERM) == 0, "could not signal the child")
        let ending = endingIfItEnds(of: identifier, within: 3)
        #expect(ending == .killed(by: SIGTERM),
                """
                three seconds after the polite signal the child had \
                \(ending.map { "ended as \($0)" } ?? "not ended at all"). This is the whole of \
                what a grace window is for, and the SIGKILL in this test's cleanup is what \
                would have performed the termination cowork reported as graceful.
                """)
    }

    @Test("a child born to a parent that ignores SIGPIPE still dies of a broken pipe")
    func aChildBornToAParentThatIgnoresSIGPIPEStillDiesOfABrokenPipe() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        // The same defect reached through ledger A4's standard defence rather than
        // A10's. A parent that writes to pipes must ignore SIGPIPE or a vanished
        // reader kills it; doing so silently changes what a *write* means in every
        // worker it spawns, and a worker that writes past a departed reader keeps
        // going where it should have stopped.
        let stream = try RawPipe()
        // The read end goes now and the write end goes at the end, and each goes
        // exactly once: closing a number a second time closes whatever this process
        // has handed to somebody else in the meantime. The pipe is the owner that
        // makes that impossible rather than merely unwritten.
        defer { stream.closeBothEnds() }
        stream.closeReadEnd()

        let identifier = try withSignalIgnoredByThisProcess(SIGPIPE) {
            try ChildProcess.spawn(
                executable: fixture,
                arguments: ["3", "stdio"],
                environment: [:],
                descriptors: InheritedDescriptors(
                    standardInput: .closed,
                    standardOutput: .inherit(stream.writeEnd),
                    standardError: .inherit(stream.writeEnd),
                    additional: [3: report.writeEnd])).processIdentifier
        }
        defer { killAndReap(identifier) }

        let ending = endingIfItEnds(of: identifier, within: 3)
        #expect(ending == .killed(by: SIGPIPE),
                """
                the child wrote to a stream with no reader left and \
                \(ending.map { "ended as \($0)" } ?? "was still running three seconds later"). \
                A worker that inherited its supervisor's ignored SIGPIPE sees EPIPE where the \
                system would have stopped it, which is a different program than the one that \
                was spawned.
                """)

        // Only reached when the child survived the write, and only to say what it saw.
        if ending != .killed(by: SIGPIPE), let observed = try? readReport(from: report.readEnd),
           let wrote = observed.probes["stdout"] {
            Issue.record("""
                the surviving child's write to the reader-less stream returned \(wrote) \
                (\(EPIPE) is EPIPE), and it reported SIGPIPE ignored: \
                \(observed.ignoredSignals.contains(SIGPIPE)).
                """)
        }
    }

    // MARK: Descriptors belonging to somebody else

    @Test("a descriptor opened by unrelated code in the parent never reaches the child")
    func anUnrelatedDescriptorNeverReachesTheChild() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        // Opened without O_CLOEXEC on purpose. A descriptor that declines to travel
        // cannot demonstrate that the spawn stopped it, and a leak test built on
        // Foundation's file handles — which set the flag themselves — passes against
        // every implementation ever written.
        let marker = try temporaryFile()
        defer { close(marker.descriptor); try? FileManager.default.removeItem(atPath: marker.path) }
        let stranger = try identity(of: marker.descriptor)

        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "hold"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .closed, standardOutput: .closed, standardError: .closed,
                additional: [3: report.writeEnd]))
        defer { killAndReap(child.processIdentifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(marker.descriptor < observed.scannedLimit,
                """
                the parent's unrelated descriptor is \(marker.descriptor) and the child only \
                looked as far as \(observed.scannedLimit). Its absence from the report would \
                mean nothing.
                """)
        #expect(!observed.identities.contains(stranger),
                """
                the child holds the parent's unrelated file. Compared by device and inode \
                rather than by number, because a leaked handle lands wherever there is room \
                and a number-only check calls that clean.
                """)
        #expect(observed.openDescriptors == [3])
    }

    @Test("children spawned concurrently each hold only their own descriptors")
    func concurrentChildrenEachHoldOnlyTheirOwn() throws {
        let fixture = try ChildFixture.path()
        let count = 4
        let reports = try (0..<count).map { _ in try RawPipe() }
        let markers = try (0..<count).map { _ in try temporaryFile() }
        defer {
            for pipe in reports { pipe.closeBothEnds() }
            for marker in markers {
                close(marker.descriptor)
                try? FileManager.default.removeItem(atPath: marker.path)
            }
        }
        let identities = try markers.map { try identity(of: $0.descriptor) }

        // Every marker is open in the parent while every spawn happens, which is the
        // only arrangement in which the defect is visible: with one dispatch there is
        // nothing for a child to inherit that it might plausibly have been given.
        final class Spawned: @unchecked Sendable {
            let lock = NSLock()
            var identifiers: [Int: pid_t] = [:]
            var failures: [String] = []
        }
        let spawned = Spawned()
        // The four threads below are handed the report channels' numbers rather than
        // the `RawPipe`s that own them. A `RawPipe` closes each end exactly once and
        // tracks that in unguarded state, so it is not `Sendable` and should not be
        // shared with anything concurrent; the spawn wants a descriptor number, which
        // is an immutable `CInt`, and nothing in this closure closes anything.
        let reportEnds = reports.map(\.writeEnd)
        DispatchQueue.concurrentPerform(iterations: count) { index in
            do {
                let child = try ChildProcess.spawn(
                    executable: fixture,
                    arguments: ["3", "hold"],
                    environment: [:],
                    descriptors: InheritedDescriptors(
                        standardInput: .closed, standardOutput: .closed, standardError: .closed,
                        additional: [3: reportEnds[index], 4: markers[index].descriptor]))
                spawned.lock.lock()
                spawned.identifiers[index] = child.processIdentifier
                spawned.lock.unlock()
            } catch {
                spawned.lock.lock()
                spawned.failures.append("child \(index): \(error)")
                spawned.lock.unlock()
            }
        }
        defer { for identifier in spawned.identifiers.values { killAndReap(identifier) } }

        #expect(spawned.failures.isEmpty, "\(spawned.failures)")
        #expect(spawned.identifiers.count == count)

        for index in 0..<count {
            let observed = try readReport(from: reports[index].readEnd)
            #expect(observed.openDescriptors == [3, 4],
                    "child \(index) holds \(observed.openDescriptors.sorted())")
            #expect(observed.descriptors[4] == identities[index],
                    "child \(index) did not get its own workspace marker at descriptor 4")
            let strangers = Set(identities).subtracting([identities[index]])
            #expect(observed.identities.isDisjoint(with: strangers),
                    "child \(index) is holding a sibling dispatch's file")
        }
        for (index, identifier) in spawned.identifiers {
            #expect(isAlive(identifier), "child \(index) died before the parent could look")
        }
    }

    @Test("a sibling dispatch cannot hold a keeper's shutdown pipe open")
    func aSiblingDispatchCannotHoldAKeepersShutdownPipeOpen() throws {
        let fixture = try ChildFixture.path()

        // The measured defect, end to end. Dispatch A's keeper waits for EOF on a
        // shutdown pipe whose only write end belongs to cowork. Dispatch B is started
        // while cowork still holds it. If B's spawn hands B that write end, releasing
        // dispatch A no longer releases its keeper, and the keeper outlives the cowork
        // that owned it. Ledger A3 is explicit that one dispatch cannot show this: the
        // leak needs a sibling to leak into.
        let shutdown = try RawPipe()
        let keeperReport = try RawPipe()
        // Both ends of both pipes are closed by name below, at the moment the story
        // being told needs them gone. The blanket cleanup is here only for the paths
        // where an expectation ends the test first, and it can be, because each end
        // closes at most once however many times it is asked.
        defer { shutdown.closeBothEnds(); keeperReport.closeBothEnds() }
        let keeper = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "holdeof", "4"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .closed, standardOutput: .closed, standardError: .closed,
                additional: [3: keeperReport.writeEnd, 4: shutdown.readEnd]))
        defer { killAndReap(keeper.processIdentifier) }
        keeperReport.closeWriteEnd()
        shutdown.closeReadEnd()   // cowork keeps only the write end from here on

        let keeperFacts = try readReport(from: keeperReport.readEnd)
        #expect(keeperFacts.openDescriptors == [3, 4], "the keeper was not born with its own two handles")

        let siblingReport = try RawPipe()
        defer { siblingReport.closeBothEnds() }
        let sibling = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "hold"],
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .closed, standardOutput: .closed, standardError: .closed,
                additional: [3: siblingReport.writeEnd]))
        defer { killAndReap(sibling.processIdentifier) }

        let siblingFacts = try readReport(from: siblingReport.readEnd)
        #expect(siblingFacts.openDescriptors == [3],
                "the second dispatch's child holds \(siblingFacts.openDescriptors.sorted())")

        // Cowork releases dispatch A.
        shutdown.closeWriteEnd()

        #expect(isAlive(sibling.processIdentifier),
                """
                the sibling died before this proved anything. A wrongly held write end is \
                released by its holder dying just as surely as by the spawn being correct, \
                and that is how the previous build's version of this test went green.
                """)

        let ending: ChildEnding
        do {
            ending = try waitForEnding(of: keeper.processIdentifier, within: 3)
        } catch {
            Issue.record("""
                the keeper never saw EOF after its dispatch was released: \(error). \
                Somebody else is holding the write end of its shutdown pipe, and the only \
                other process born since it was made is the sibling dispatch.
                """)
            keeperReport.closeReadEnd()
            return
        }
        #expect(ending == .exited(0), "the keeper ended as \(ending) rather than on a clean EOF")
        #expect(isAlive(sibling.processIdentifier),
                "the sibling must still be alive: it is the process whose handles were in question")
        keeperReport.closeReadEnd()
    }

    // MARK: What else the child is born with

    @Test("the child's argument vector is the executable followed by exactly what was declared")
    func theChildsArgumentVectorIsTheExecutableThenTheDeclaredArguments() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        // Flag-shaped and space-bearing text included deliberately: the primitive
        // hands argv to the kernel and no shell is involved, so text that looks like
        // an option or like two words is one argument and stays one argument.
        let declared = ["3", "exit", "--not-a-flag", "two words", "-"]
        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: declared,
            environment: [:],
            descriptors: InheritedDescriptors(
                standardInput: .closed, standardOutput: .closed, standardError: .closed,
                additional: [3: report.writeEnd]))
        defer { killAndReap(child.processIdentifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.arguments == [fixture] + declared,
                "the child saw \(observed.arguments)")
    }

    @Test("the child's environment is exactly what was declared, not the parent's")
    func theChildsEnvironmentIsExactlyWhatWasDeclared() throws {
        let fixture = try ChildFixture.path()
        let report = try RawPipe()
        defer { report.closeBothEnds() }

        // `PATH` is in this process's environment with a very different value. An
        // environment that arrives merged rather than replaced is the same class of
        // leak as an inherited descriptor, and just as invisible from the parent.
        let declared = ["COWORK_TEST_MARKER": "present", "PATH": "/nowhere"]
        let child = try ChildProcess.spawn(
            executable: fixture,
            arguments: ["3", "exit"],
            environment: declared,
            descriptors: InheritedDescriptors(
                standardInput: .closed, standardOutput: .closed, standardError: .closed,
                additional: [3: report.writeEnd]))
        defer { killAndReap(child.processIdentifier) }

        let observed = try readReport(from: report.readEnd)
        #expect(observed.environment == ["COWORK_TEST_MARKER=present", "PATH=/nowhere"],
                "the child's environment is \(observed.environment.sorted())")
    }
}

/// A real file, opened the ordinary way, with no `O_CLOEXEC`.
func temporaryFile() throws -> (descriptor: CInt, path: String) {
    let path = NSTemporaryDirectory() + "cowork-spawn-marker-\(UUID().uuidString)"
    let descriptor = open(path, O_CREAT | O_RDWR, 0o600)
    guard descriptor >= 0 else {
        throw FixtureError.systemCallFailed("open(2) on \(path)", errno: errno)
    }
    return (descriptor, path)
}
