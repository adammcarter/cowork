@testable import CoworkKit
import Foundation
import Testing

/// What a store that cannot hold a launch window answers — and the direction
/// that answer must point.
///
/// **Written because a mutation survived.** `DispatchRecords`' default
/// `launching(_:owner:)` was changed from `.notCommitted` to `.committed`, and
/// all 2,900 tests stayed green.
///
/// Its own comment says why the direction is the whole point:
///
/// > an authorisation nobody recorded must refuse the launch, so a store that
/// > cannot hold `launching` stops the spawn instead of quietly permitting one
/// > nothing could later account for.
///
/// For an argv backend the spawn IS the disclosure of the task, and no later
/// kill takes it back. A default that failed OPEN would disclose a task on the
/// strength of a record nobody kept.
///
/// **Why nothing caught it, and why the test is still worth having.** Both
/// stores in this repository — `FileSystemDispatchRecords` and
/// `InMemoryDispatchRecords` — implement `launching` themselves, so the default
/// is unreachable today and no existing test could have exercised it. That
/// makes it a defaulted SAFETY DIRECTION on a public protocol, inherited by any
/// store written later that does not think about launch windows. The failure
/// mode is a future conformer silently getting fail-open behaviour, which is
/// exactly the class of thing that is never noticed until it matters.
///
/// So the conformer lives here: the smallest store the protocol will accept,
/// implementing nothing it can inherit.
@Suite
struct AStoreWithNoLaunchWindowFailsClosedTests {

    /// A store with no notion of a launch window. It implements only what the
    /// protocol has no default for, which is the point — everything else is
    /// inherited, including the two answers under test.
    private struct MinimalStore: DispatchRecords {
        func write(_ record: DispatchRecord) throws -> Durability { .committed(Generation(value: 1)) }
        func start(_ id: DispatchID) throws -> Durability { .committed(Generation(value: 2)) }
        func settle(_ id: DispatchID, as verdict: Verdict,
                    with output: RetainedOutput?) throws -> Durability {
            .committed(Generation(value: 3))
        }
        func record(_ id: DispatchID) throws -> DispatchRecord? { nil }
    }

    private let id = DispatchID(value: "d_NO_WINDOW")

    @Test func `a store that keeps no launch window authorises nothing`() throws {
        let answer = try MinimalStore().launching(id, owner: nil)

        guard case let .notCommitted(because) = answer else {
            Issue.record("""
            a store that installed NOTHING answered \(answer). The caller reads that as an \
            authorisation and spawns — and for an argv backend the spawn is the disclosure of \
            the task, which no later kill takes back.
            """)
            return
        }
        #expect(because.contains(id.value),
                "and it names which dispatch was not authorised: \(because)")
    }

    @Test func `a store that authorised nothing registers no spawn either`() throws {
        // The other half. A store that admitted it could not authorise must not
        // then accept a registration for the spawn it never permitted, or the
        // guardian is told it has a slot nothing accounted for.
        let answer = try MinimalStore().spawned(id, owner: nil)

        guard case let .notCommitted(because) = answer else {
            Issue.record("""
            a spawn was registered against a store that never authorised a launch: \(answer)
            """)
            return
        }
        #expect(because.contains(id.value), "named, not merely refused: \(because)")
    }

    @Test func `the answers are different sentences, not one reused refusal`() throws {
        // Both refuse, and they refuse DIFFERENT things — one an authorisation,
        // one a registration. A caller diagnosing a store that fails here needs
        // to know which call it was.
        guard case let .notCommitted(authorising) = try MinimalStore().launching(id, owner: nil),
              case let .notCommitted(registering) = try MinimalStore().spawned(id, owner: nil) else {
            Issue.record("both should have refused"); return
        }
        #expect(authorising != registering,
                "two different refusals, so a reader can tell which call produced one")
    }
}
