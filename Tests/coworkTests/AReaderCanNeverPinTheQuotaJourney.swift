//: @use-case:dispatch.purge.a_reader_can_never_pin_the_quota_for_ever
import Foundation
import Testing

/// The journey for `dispatch.purge.a_reader_can_never_pin_the_quota_for_ever`.
///
/// The spike measured this rather than reasoning about it. An 8.6 MB
/// generation, a reader holding it open mid-page, then `unlink`:
///
/// ```
///   directory entry gone?            True
///   reader still reading it?         8,599,936 more bytes came back
///   disk freed by the unlink:       -4,096 bytes      ← NOTHING
///   disk freed after reader closed:  8,581,120 bytes
/// ```
///
/// So a purge that waits for the last reader before it acts waits for something
/// no deadline governs — a descriptor left open pins a generation and its share
/// of the ceiling for as long as its holder lives. The ceiling has to be
/// enforced in bounded time whatever anybody is reading, and cowork has to keep
/// serving while it happens.
///
/// **What this row does NOT assert is which way the accounting goes when a
/// lease expires with a descriptor still open.** The design names that as an
/// open question and does not answer it, so nothing here invents an answer.
@Suite
struct AReaderCanNeverPinTheQuotaJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// A process outside cowork holding a generation open, mid-read.
    ///
    /// Outside on purpose: a person with `less`, a backup agent and an editor
    /// all arrive looking exactly like this, and none of them will ask cowork
    /// for a lease first.
    private func holder(of generation: URL, ready: String, go: String,
                        remaining: String) throws -> Process {
        let script = try stage.script("holder", """
        exec 9< '\(generation.path)'
        dd bs=1 count=1 <&9 > /dev/null 2>&1
        : > '\(ready)'
        n=0
        while [ ! -f '\(go)' ] && [ $n -lt 600 ]; do sleep 0.1; n=$((n+1)); done
        cat <&9 | wc -c > '\(remaining)' 2>/dev/null
        """)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script]
        try process.run()
        return process
    }

    private func appeared(_ path: String, within seconds: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path) { return true }
            usleep(20000)
        }
        return false
    }

    @Test func `a held descriptor never stalls the ceiling or the station`() throws {
        #expect(canaryIsAbsent)
        let ceiling = 262_144
        let environment = try stage.configured(
            stage.backend("pinned", running: try stage.script("pinned", noisyWorker(lines: 1200)))
                + sealedCeiling(ceiling))

        let early = try ranInOrder(2, to: "pinned", in: environment, labelled: "the early runs")
        let oldest = early[0]
        let generation = try #require(
            sealedGenerations(under: records).first { $0.dispatch == oldest }?.file,
            "the first run sealed nothing, so there is no generation to hold open")

        let ready = stage.path("holder-ready")
        let go = stage.path("holder-go")
        let remaining = stage.path("holder-remaining")
        let reader = try holder(of: generation, ready: ready, go: go, remaining: remaining)
        defer {
            FileManager.default.createFile(atPath: go, contents: Data())
            reader.waitUntilExit()
        }
        #expect(appeared(ready), "the holder never opened the generation, so nothing is pinned")

        // Bounded, and measured rather than assumed: a build that waited for
        // the last descriptor before acting would spend the holder's whole life
        // here instead of a couple of dispatches' worth of seconds.
        let started = Date()
        _ = try ranInOrder(2, to: "pinned", in: environment, labelled: "the runs that overflow")
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 45, """
        enforcing the ceiling took \(Int(elapsed))s with one descriptor held open. waiting for \
        the last reader is waiting on something no deadline governs.
        """)

        let listing = try listedPage(from: environment)
        #expect(!listing.isError, """
        the station stopped answering while a reader held a generation open: \
        \(listing.raw.prefix(400))
        """)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        the sealed generations occupy \(onDisk) bytes against a ceiling of \(ceiling) while one \
        of them is held open. a reader may cost the ACCOUNTING its certainty; it may not \
        suspend the ceiling:
        \(sealedBytesBreakdown(under: records))
        """)

        let page = try outputPage(from: environment, id: oldest, source: "stdout")
        #expect(page.state == "purged", """
        the pinned generation is still served as though nothing had happened: \(page.summary)
        """)
        #expect(page.reason == "generation_deleted", "\(page.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `an unlink revokes nothing a reader already holds`() throws {
        // The premise the whole shape rests on, and it is a fact about the
        // PLATFORM rather than about cowork: whatever purge did to the
        // directory entry, the descriptor opened before it still reads the
        // generation to the end. That is why the deletion point and the
        // accounting point cannot be the same moment — crediting the ceiling at
        // unlink would admit capture the disk cannot hold.
        let environment = try stage.configured(
            stage.backend("open", running: try stage.script("open", noisyWorker(lines: 1200)))
                + sealedCeiling(262_144))
        let early = try ranInOrder(2, to: "open", in: environment, labelled: "the early runs")
        let generation = try #require(
            sealedGenerations(under: records).first { $0.dispatch == early[0] }?.file)
        let sealedSize = try #require(
            sealedGenerations(under: records).first { $0.dispatch == early[0] }?.bytes)

        let ready = stage.path("open-ready")
        let go = stage.path("open-go")
        let remaining = stage.path("open-remaining")
        let reader = try holder(of: generation, ready: ready, go: go, remaining: remaining)
        #expect(appeared(ready))

        _ = try ranInOrder(2, to: "open", in: environment, labelled: "the runs that overflow")

        FileManager.default.createFile(atPath: go, contents: Data())
        reader.waitUntilExit()
        let counted = (try? String(contentsOfFile: remaining, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let read = Int(counted ?? "") ?? -1
        #expect(read == sealedSize - 1, """
        a reader that opened the generation before the ceiling was enforced got \(read) of the \
        \(sealedSize - 1) bytes it had left to read. the bytes are not gone from the world when \
        the name is, and any accounting that credits itself at unlink is overstating what the \
        disk gave back.
        """)
    }
}
//: @use-case:end dispatch.purge.a_reader_can_never_pin_the_quota_for_ever
