@testable import CoworkKit
import Foundation
import Testing

/// ABSENT AND EMPTY ARE DIFFERENT ANSWERS, AND THE DATA KEEPS THEM APART.
///
/// This codebase draws that line deliberately, all over, and it draws it BOTH
/// WAYS — which is what makes it easy to lose in a second view:
///
/// ```
///   a key cowork STATES with its own word     "nobody supplied one" / "none
///                                             applied" / "none observed" / 0.
///                                             The line is the fact, and an
///                                             absent line would read as a
///                                             build that forgot to say.
///
///   a key cowork DOES NOT STATE               there is nothing to say: the
///                                             dispatch named no model, the row
///                                             selects no driver, nothing was
///                                             probed. A word here would be
///                                             cowork stating something nobody
///                                             established.
/// ```
///
/// A structured view that turned both into `null` would collapse the two, and
/// the collapse is silent — a caller reading `null` cannot tell "cowork looked
/// and there was nothing" from "cowork never looked". So: cowork's own word
/// travels as a value, and the second kind has no member at all.
@Suite
struct TheDataKeepsAbsentApartFromEmptyTests {

    private func members(_ value: AnswerValue) -> [String: AnswerValue] {
        guard case let .object(members) = value else { return [:] }
        return Dictionary(members.map { ($0.key, $0.value) },
                          uniquingKeysWith: { first, _ in first })
    }

    private func members(_ answer: Answer) -> [String: AnswerValue] {
        members(answer.structured)
    }

    // MARK: A dispatch nobody told very much about

    private var plain: DispatchStatus {
        DispatchStatus(id: DispatchID(value: "d_plain"), backend: "worker",
                       intent: nil, task: "do the thing",
                       workspace: nil, state: .running, verdict: nil,
                       containment: .pending, outputSettlement: .pending,
                       output: nil, session: nil, standing: nil, continuation: nil)
    }

    /// **One.** The intent, which cowork states with a word of its own.
    @Test func `an unlabelled dispatch says so, in cowork's own word, as data`() {
        let data = members(plain.answer(after: nil))
        #expect(data["intent-display"] == .string("none supplied"), """
            a record written before intents existed must SAY so. An absent member reads as a \
            build that does not report labels, which is a different fact from a dispatch nobody \
            labelled.
            """)
    }

    /// **Two.** The model, which cowork does not state at all.
    @Test func `a dispatch that named no model states no model at all`() {
        let data = members(plain.answer(after: nil))
        #expect(data["model"] == nil, """
            a `model` member on a dispatch that named none would be cowork stating something the \
            caller never supplied — and `null` would be worse, because a caller cannot tell it \
            from a model whose name is empty.
            """)
        #expect(data["effort"] == nil, "the same rule, on the model's twin")
    }

    /// **Three.** The workspace, which states a word where a choice was made and
    /// says nothing at all about a boundary nobody bought.
    @Test func `no directory action is a choice that is said, and its semantics are not`() {
        let data = members(plain.answer(after: nil))
        #expect(data["workspace"] == .string("none applied"), """
            applying no directory action is a choice somebody made, and an absent member reads as \
            a workspace nobody recorded.
            """)
        #expect(data["workspace-semantics"] == nil, """
            a guessed boundary is worse than an absent one: no grant was made, so there is \
            nothing this run can say about what one bought.
            """)
    }

    /// **Four.** A repeated key with nothing in it is silence, not an empty list.
    @Test func `a dispatch with no diagnostics states no diagnostics`() {
        let data = members(plain.answer(after: nil))
        #expect(data["diagnostic"] == nil, """
            the text renders no `diagnostic:` line at all, so an empty array here would be the \
            data making a claim — "cowork looked and there were none" — that the text does not.
            """)
    }

    /// And the liveness region, which is absent rather than empty when nobody
    /// could look. The one place a whole REGION is at stake rather than a field.
    @Test func `a reader that could not look at the mirror states no liveness region`() {
        let data = members(plain.answer(after: nil))
        #expect(data["liveness"] == nil, """
            an empty `liveness` object would be cowork reporting a look it never made. `nil` \
            renders no fence on the wire, and it states no member here.
            """)
    }

    // MARK: What a snapshot holds and does not

    private func snapshot() throws -> Configuration {
        try Configuration.read(source: """
        [cli.plain]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """)
    }

    /// **Five.** Zero is SAID, and it is said as a number rather than as
    /// silence — the one value a build is most likely to express as nothing.
    @Test func `an account of nothing unimplemented is stated, and stated as zero`() async throws {
        let answer = try await Capabilities(configuration: try snapshot()) { _, _ in
            EndpointRelay.Received(status: nil, body: Data(), oversize: false, faultCode: nil)
        }.answer(credentials: EnvironmentCredentials(environment: [:]))
        let data = members(answer.structured)
        #expect(data["configuration-unimplemented-count"] == .number(0), """
            a caller that has to infer "nothing was skipped" from silence cannot tell it from a \
            build that forgot to say.
            """)
        #expect(data["configuration-unimplemented"] == .list([]),
                "and the list it counts is there, empty, rather than missing")
    }

    /// **Six.** A row that selects no session driver states no driver — where
    /// the two words beside it, `interactive` and `resume`, are stated either
    /// way because every row answers the same two questions.
    @Test func `a row with no session driver states none, while its two words still answer`() async throws {
        let answer = try await Capabilities(configuration: try snapshot()) { _, _ in
            EndpointRelay.Received(status: nil, body: Data(), oversize: false, faultCode: nil)
        }.answer(credentials: EnvironmentCredentials(environment: [:]))
        guard case let .list(backends)? = members(answer.structured)["backends"],
              let row = backends.first else {
            Issue.record("the snapshot served no row to look at")
            return
        }
        let data = members(row)
        #expect(data["session-driver-display"] == nil, """
            a driver member on a row that selects none would name a protocol nobody chose.
            """)
        #expect(data["interactive"] == .string("not_declared"))
        #expect(data["resume"] == .string("not_declared"), """
            these two are SAID either way, so a caller never has to interpret an absence — which \
            is the opposite rule from the driver above, and both are deliberate.
            """)
    }

    // MARK: A probe with nothing to probe

    /// **Seven.** `backend_prove` against a configuration that names nothing
    /// answers with the revision and no backend — an absent region, not an
    /// empty one.
    @Test func `a probe with nothing configured states no backend at all`() async throws {
        let empty = try Configuration.read(source: "")
        let registry = Registry(records: InMemoryDispatchRecords(), owner: .minted())
        let hands = Hands(configuration: empty,
                          dispatcher: Dispatcher(configuration: empty, registry: registry),
                          registry: registry)
        let data = members(try await hands.answer(for: "nothing").structured)
        #expect(data["configuration-snapshot-revision"] != nil,
                "the snapshot this answer came from is always said")
        #expect(data["backend"] == nil, """
            an empty object here would be cowork reporting a probe it never made — the same \
            collapse `null` would make, wearing a different shape.
            """)
    }
}
