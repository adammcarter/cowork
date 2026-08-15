@testable import CoworkKit
import Foundation
import Testing

/// The launch token tells two ATTEMPTS apart, not merely cowork from a forger.
///
/// **Written because a mutation survived.** `LaunchToken.init()` was changed to
/// mint one constant value for every authorisation and the whole suite stayed
/// green — including `LaunchHandshakeTests/a registration nobody authorised is
/// refused`, whose own comment names this risk:
///
/// > Without the check, a stale guardian from an earlier attempt could register
/// > itself over a slot it no longer owns.
///
/// That test hands in `LaunchToken(value: "not-ours")`. A string nobody minted
/// never matches whatever the mint produces, so the assertion holds whether the
/// mint is unique per attempt or the same value every time. It proves cowork
/// refuses an OBVIOUS FORGERY and says nothing about the property the token
/// exists for.
///
/// **What chasing the mutation turned up is worth more than the mutation.**
/// The stale-guardian scenario cannot be reached through this API at all:
/// `Registry.authorizeLaunch` asks the store to install `launching`, and the
/// store INSTALLS NOTHING for a second authorisation of one dispatch, so the
/// second attempt comes back `persistenceFault` rather than holding a token.
/// The comment describes a risk the design already forecloses one layer down —
/// a stale guardian never gets a live slot to take because it never gets a
/// second authorisation.
///
/// So this suite pins the property that IS reachable and that the mutation
/// genuinely breaks: a token names an attempt, never a dispatch. Deliberately
/// not written: a test that manufactures two live authorisations by reaching
/// past the store, which would assert against a state cowork cannot produce.
@Suite
struct AStaleGuardianCannotTakeALiveSlotTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("stale-guardian-\(UUID().uuidString)")
    }

    private func registry() throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root),
                 owner: Epoch(value: "epoch-ours"))
    }

    private func admitted(_ registry: Registry, _ id: DispatchID) async throws {
        try await registry.admit(
            DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
    }

    @Test func `two authorisations never share a token`() async throws {
        // If the token identified the DISPATCH rather than the ATTEMPT, these
        // two would match — and so would a superseded attempt and a live one,
        // wherever the layers below stop foreclosing that. The check that
        // refuses a stale registration can only be worth something while the
        // values it compares are actually different.
        let registry = try registry()
        let first = DispatchID(value: "d_STALE_ONE")
        let second = DispatchID(value: "d_STALE_TWO")
        try await admitted(registry, first)
        try await admitted(registry, second)

        guard case let .proceed(one, _) = await registry.authorizeLaunch(first),
              case let .proceed(two, _) = await registry.authorizeLaunch(second) else {
            Issue.record("both launches should have been authorised"); return
        }

        #expect(one != two, """
        two authorisations were handed the same token. Then a token names nothing about \
        which attempt it belongs to, and `registerSpawn`'s comparison can only ever catch a \
        value nobody minted — which is exactly what the existing forged-token test does.
        """)
    }

    @Test func `a second authorisation for one dispatch is refused outright`() async throws {
        // The other half of why the stale guardian cannot happen, pinned so it
        // stays true. If this ever starts returning `.proceed`, the scenario in
        // LaunchHandshakeTests' comment becomes reachable and needs the test
        // this suite deliberately does not contain.
        let registry = try registry()
        let id = DispatchID(value: "d_STALE_SLOT")
        try await admitted(registry, id)

        guard case .proceed = await registry.authorizeLaunch(id) else {
            Issue.record("the first launch should have been authorised"); return
        }
        let second = await registry.authorizeLaunch(id)

        guard case .persistenceFault = second else {
            Issue.record("""
            a second launch was authorised for a dispatch that already had one. Two live \
            tokens for one slot is the state the stale-guardian refusal exists for, and \
            nothing in this repository tests it. Got: \(second)
            """)
            return
        }
    }
}
