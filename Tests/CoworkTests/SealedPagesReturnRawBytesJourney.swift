//: @use-case:dispatch.output.a_sealed_page_returns_the_bytes_the_worker_wrote
import Foundation
import Testing

/// The journey for `dispatch.output.a_sealed_page_returns_the_bytes_the_worker_wrote`.
///
/// `Transcript` holds a `String`. A worker that writes a byte which is not
/// valid UTF-8 therefore has that byte replaced on the way in, and the original
/// is gone — `isValidText: false` marks the damage honestly and cannot undo it.
/// That is the right shape for a text summary and the wrong one for a store, so
/// the rings and the sealed generation hold RAW BYTES and text becomes a
/// derived view.
///
/// Which is a claim only a real worker can settle: the bytes have to travel a
/// real pipe, a real read buffer, a real ring and a real file before anybody
/// can say they survived it.
@Suite
struct SealedPagesReturnRawBytesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func ran(_ worker: String, named name: String) throws
        -> (id: String, environment: [String: String])
    {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: write bytes", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment).replies
        return (identifier(replies[2]), environment)
    }

    @Test func `every byte value survives the round trip`() throws {
        // 0 through 255 inclusive: NUL, every C0 control, every high byte, and
        // sequences that are not valid UTF-8 in any position. A store that
        // decoded these into a String would hand back replacement characters and
        // there would be no way back.
        #expect(canaryIsAbsent)
        let run = try ran(everyByteValueWorker, named: "binary")

        let read = try everyOutputByte(from: run.environment, id: run.id, source: "stdout")
        #expect(read.count == everyByteValue.count,
                "wrote \(everyByteValue.count) bytes and read back \(read.count)")
        #expect(read == everyByteValue, "the bytes came back changed, not merely short")
        #expect(canaryIsAbsent)
    }

    @Test func `a page says how its bytes are encoded`() throws {
        // JSON cannot carry arbitrary bytes as a string, so the payload travels
        // base64 under an explicit encoding. A page that named no encoding would
        // leave a caller guessing whether it had bytes or a rendering of them.
        let run = try ran(everyByteValueWorker, named: "encoded")

        let page = try outputPage(from: run.environment, id: run.id, source: "stdout")
        #expect(page.contentEncoding == "base64", "\(page.summary)")
        #expect(page.bytes != nil, "the content line was not the base64 the page claims")
    }

    @Test func `the text view says out loud that it is lossy`() throws {
        // The derived view is allowed to be lossy. It is not allowed to be
        // quietly lossy: ADR 020 clause 9 is that lossy replacement without a
        // marker is the thing that is forbidden, not the replacement itself.
        let run = try ran("""
        printf 'OUTPUT JOURNEY: '
        printf '\\377\\376'
        """, named: "notext")

        let view = try outputPage(from: run.environment, id: run.id, source: "stdout",
                                  view: "text")
        #expect(view["replaced"] == "true", "\(view.summary)")
        let text = try #require(view.text, "a text view with no text: \(view.summary)")
        #expect(text.contains("OUTPUT JOURNEY: "))

        // And the same page read as bytes still has the byte the text view could
        // not render, which is the whole reason the two views both exist.
        let bytes = try everyOutputByte(from: run.environment, id: run.id, source: "stdout")
        #expect(bytes.contains(0xFF), "the raw view lost what the text view only marked")
    }

    @Test func `each channel carries its own payload`() throws {
        // ADR 020 clause 2. Which channel said a thing is part of what it means,
        // and a merged view would invent an interleaving cowork never observed.
        let run = try ran("""
        printf 'OUTPUT JOURNEY: the answer'
        printf 'OUTPUT JOURNEY: the warning' >&2
        """, named: "twochannels")

        let out = String(decoding: try everyOutputByte(from: run.environment, id: run.id,
                                                       source: "stdout"), as: UTF8.self)
        let errors = String(decoding: try everyOutputByte(from: run.environment, id: run.id,
                                                          source: "stderr"), as: UTF8.self)
        #expect(out == "OUTPUT JOURNEY: the answer")
        #expect(errors == "OUTPUT JOURNEY: the warning")
    }

    @Test func `a channel that said nothing is empty rather than missing`() throws {
        // The one run that establishes emptiness. Everything else that comes
        // back with no bytes — a lost owner, a failed seal, a purge — is a
        // different answer, and a caller acts on each of them differently.
        let run = try ran("printf 'OUTPUT JOURNEY: only on stdout'", named: "quiet")

        let page = try outputPage(from: run.environment, id: run.id, source: "stderr")
        #expect(page.state == "available", "\(page.summary)")
        #expect(page.end == "eof", "it really did reach the end of the channel")
        #expect(page.bytesRetained == "0")
        #expect((page.bytes?.count ?? 0) == 0)
        #expect(page.cursor == nil, "there is nothing to continue")
    }
}
//: @use-case:end dispatch.output.a_sealed_page_returns_the_bytes_the_worker_wrote
