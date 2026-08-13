import Foundation
import Testing

@testable import CoworkKit

/// ADR 016 clause 3 and ADR 021 clause 3, which decide the same thing twice:
///
/// > Cowork mints a full-strength random identifier, reserves a dispatch
/// > directory with exclusive creation, and **retries on collision** before
/// > writing the durable record or starting work.
///
/// > Cowork mints a full-strength random ID and creates its directory
/// > exclusively. **A collision retries with another ID**; an existing directory
/// > is never adopted as a new dispatch.
///
/// The store's half was already right and stays untouched: exclusive creation,
/// and a taken name is REFUSED rather than adopted — `writing over an identifier
/// already in use is refused` pins that, and adopting somebody else's directory
/// would hand a live dispatch's record to a second dispatch. What was missing is
/// the other half. A refusal that reaches the caller is not a retry, and a
/// caller who asked for one dispatch got a persistence fault instead.
///
/// Both halves matter and they pull against each other, so both are pinned here:
/// a collision must NOT end the dispatch, and it must ALSO not spin for ever
/// against a store that refuses everything. A UUID collision is astronomical; a
/// store that answers "taken" to every name is not, and an unbounded retry there
/// would wedge the whole server rather than report a fault.
@Suite
struct AMintedIdentifierThatCollidesIsRetriedTests {
    private let records = InMemoryDispatchRecords()

    private func registry() -> Registry {
        Registry(records: records, owner: Epoch.minted())
    }

    private func queued(_ id: DispatchID, task: String) -> DispatchRecord {
        DispatchRecord(id: id, backend: "helper", task: task, workspace: nil)
    }

    /// A minter handing out a scripted sequence, and counting how often it was
    /// asked. The count is what tells a bounded retry from an unbounded one.
    private final class Minter: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: [DispatchID]
        private let fallback: DispatchID
        private(set) var asked = 0

        init(_ sequence: [DispatchID], thenAlways fallback: DispatchID) {
            remaining = sequence
            self.fallback = fallback
        }

        func mint() -> DispatchID {
            lock.withLock {
                asked += 1
                return remaining.isEmpty ? fallback : remaining.removeFirst()
            }
        }
    }

    @Test func `mints another identifier when the one it reserved is already taken`() async throws {
        let taken = DispatchID(value: "d_taken")
        let free = DispatchID(value: "d_free")
        try records.write(queued(taken, task: "the dispatch that got there first"))
        let minter = Minter([free], thenAlways: DispatchID(value: "d_never"))

        let admitted = try await registry().admit(queued(taken, task: "the one that collided"),
                                            mintingWith: minter.mint)

        #expect(admitted == free, """
        a collision must retry with ANOTHER identifier rather than reaching the caller as a \
        fault. The caller asked for a dispatch, and cowork's own minting is the only thing \
        that went wrong: \(admitted.value)
        """)
        #expect(minter.asked == 1, "one collision, one re-mint: \(minter.asked)")
        // The observable consequence, and the reason this is not just about a
        // return value: BOTH dispatches exist afterwards, under their own names
        // and with their own tasks. A build that adopted the taken directory
        // would have one record here, with the first dispatch's task erased.
        #expect(try records.record(taken)?.task == "the dispatch that got there first", """
        an existing directory is never adopted as a new dispatch — the record that was \
        already there is untouched
        """)
        #expect(try records.record(free)?.task == "the one that collided")
    }

    @Test func `keeps retrying while the names it mints keep colliding`() async throws {
        let taken = DispatchID(value: "d_taken")
        let alsoTaken = DispatchID(value: "d_also_taken")
        let free = DispatchID(value: "d_free")
        try records.write(queued(taken, task: "first"))
        try records.write(queued(alsoTaken, task: "second"))
        let minter = Minter([alsoTaken, free], thenAlways: DispatchID(value: "d_never"))

        let admitted = try await registry().admit(queued(taken, task: "third"),
                                            mintingWith: minter.mint)

        #expect(admitted == free)
        #expect(minter.asked == 2, """
        the retry is a loop and not a single second chance — one attempt after a collision \
        would leave the second collision reaching the caller: \(minter.asked)
        """)
    }

    /// The other side of the same rule, and the reason the loop is bounded.
    ///
    /// A store answering "taken" to everything is a store that is broken, not a
    /// run of bad luck. Retrying it for ever would hang the caller and every
    /// caller after them; the honest answer is the refusal, which is what the
    /// store said in the first place.
    @Test func `gives up and reports the refusal rather than spinning for ever`() async throws {
        let always = DispatchID(value: "d_always_taken")
        try records.write(queued(always, task: "the only record there will ever be"))
        let minter = Minter([], thenAlways: always)

        let refusal = await #expect(throws: DispatchRecordRefusal.self) {
            try await registry().admit(queued(always, task: "hopeless"), mintingWith: minter.mint)
        }

        #expect(refusal == .identifierAlreadyUsed(always), """
        and it is the store's own refusal, not a word invented here: the caller learns the \
        identifier could not be reserved
        """)
        #expect(minter.asked > 0 && minter.asked <= 8, """
        bounded: it tried again rather than giving up at once, and it stopped rather than \
        looping for ever: \(minter.asked)
        """)
    }

    @Test func `never re-mints when the identifier it was given is free`() async throws {
        let free = DispatchID(value: "d_free")
        let minter = Minter([], thenAlways: DispatchID(value: "d_never_needed"))

        let admitted = try await registry().admit(queued(free, task: "no collision here"),
                                            mintingWith: minter.mint)

        #expect(admitted == free, "the identifier the caller's record already carried")
        #expect(minter.asked == 0, """
        the ordinary path mints nothing extra. A build that re-minted unconditionally would \
        return an identifier nobody could correlate with the record it was handed: \(minter.asked)
        """)
    }
}
