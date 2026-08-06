import CoworkKit
import Foundation
import Testing

/// What `Dispatcher` decides about a `provider/model` backend, and in what
/// order, before anything can be transmitted.
///
/// The subject is admission and nothing past it. Every refusal here happens
/// with no process, no socket and no record, which is why it belongs beside the
/// other admission rules rather than in a journey: a rule that can only be
/// checked by performing a run can only be checked against the runs somebody
/// thought to stage.
///
/// ```
///   1  an empty task                     the refusal CLI dispatch already makes
///   2  a model whose provider is         nothing to address
///      not declared
///   3  a model the profile does not      configured globally, masked here
///      make visible
///   4  a provider whose credential       resolved ONCE, at admission, and that
///      reference does not resolve        exact value is what the request uses
/// ```
///
/// The order is the point rather than the membership. `Provider.resolvedCredential`
/// already throws `credentialMissing(reference:)` and has no caller anywhere in
/// the build; giving it one in the wrong place is how a model this project may
/// not even name ends up disclosing which variable somebody forgot to set.
@Suite
struct AModelIsAdmittedBeforeItsTaskTravelsTests {
    /// One CLI backend, so a station always has something a project can see —
    /// otherwise a masking refusal has nothing to offer as an alternative and
    /// every arm below reads the same.
    static let helper = Descriptor(executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw)

    /// A variable name no machine sets and no fixture exports. The refusal has
    /// to NAME it, and a name that could plausibly be in an environment would
    /// make the assertion depend on the machine.
    static let absent = CredentialReference(form: .environment,
                                            name: "COWORK_RED_ENDPOINT_ABSENT_TOKEN")

    /// Port 1 on the loopback, which nothing may listen on. A unit test that
    /// reached a real endpoint would be a journey wearing the wrong suite's
    /// name, and this address makes the connection fail instantly if the branch
    /// under test ever does open one.
    static let nowhere = "http://127.0.0.1:1"

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    /// A provider naming a credential nothing can resolve, visible to everybody.
    private var withUnresolvableCredential: Configuration {
        Configuration(backends: ["helper": Self.helper],
                      providers: ["omlx": Provider(baseURL: Self.nowhere,
                                                   credential: Self.absent)])
    }

    /// The same provider, masked: declared globally, left out of the profile
    /// this project selected.
    private var maskedAndUnresolvable: Configuration {
        Configuration(backends: ["helper": Self.helper],
                      providers: ["omlx": Provider(baseURL: Self.nowhere,
                                                   credential: Self.absent)],
                      profiles: [Profile(name: "safe", members: [.cli("helper")])],
                      selection: .selecting(["safe"]))
    }

    @Test func `refuses a model whose credential the environment never set, and names it`() async
        throws
    {
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.withUnresolvableCredential)
                .dispatch(task: "summarise the release notes", backend: "omlx/qwen",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.kind == "refused", """
        a credential nobody set is the caller's to correct, not cowork failing at its own job.
        """)
        #expect(refusal.message.contains(Self.absent.name), """
        the refusal does not name the variable that is missing, so a caller is told the \
        dispatch failed and nothing about which of the two fixes to apply. What came back: \
        \(refusal.message)
        """)
        #expect(!refusal.message.contains("no such backend"), """
        a model whose provider IS declared came back as an unknown backend. The row is in the \
        user's own file; answering that it does not exist denies something they can see: \
        \(refusal.message)
        """)
        #expect(control.calls.isEmpty, "a refused dispatch touched the process seam")
    }

    @Test func `refuses a model the project's profile does not make visible`() async throws {
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.maskedAndUnresolvable)
                .dispatch(task: "summarise the release notes", backend: "omlx/qwen",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("not available to this project"), """
        a masked MODEL is refused as though it had never been configured. A typo and a \
        decision somebody made about this project have different fixes, and ADR 012 clause 6 \
        binds profile filtering to dispatch for models exactly as it does for CLI rows. \
        What came back: \(refusal.message)
        """)
        #expect(control.calls.isEmpty)
    }

    @Test func `resolves a credential only after the model is one this project may name`() async
        throws
    {
        // The ordering, and it is not tidiness. A masked model whose provider
        // also has an unresolvable credential must refuse as MASKED: refusing
        // on the credential would tell a project that cannot name this model
        // which variable its owner forgot to set.
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.maskedAndUnresolvable)
                .dispatch(task: "summarise the release notes", backend: "omlx/qwen",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(!refusal.message.contains(Self.absent.name), """
        the credential was resolved for a model this project may not name, and its absence \
        was reported: \(refusal.message)
        """)
        #expect(refusal.message.contains("not available to this project"),
                "\(refusal.message)")
    }

    @Test func `refuses an empty task before it asks anything about the model`() async {
        // The control on the order's other end. This one passes today and must
        // go on passing: an empty task is refused for every backend kind before
        // the backend is looked at, so a build that moved the credential check
        // earlier would be visible here rather than only in production.
        await #expect(throws: Dispatcher.Failure.refused(.emptyTask)) {
            try await self.dispatcher(self.withUnresolvableCredential)
                .dispatch(task: "", backend: "omlx/qwen", workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses a model whose provider is not declared at all`() async throws {
        // The first line of the refusal list and the only one with no test.
        // `nosuch` is not masked, not unrunnable and not misconfigured — there
        // is simply nothing to address, and a build that reached the relay
        // branch on the SHAPE of the name would try to open a connection to a
        // base URL it does not have.
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.withUnresolvableCredential)
                .dispatch(task: "summarise the release notes", backend: "nosuch/qwen",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.kind == "refused", """
        a name nothing in the configuration matches is the caller's to correct, not cowork \
        failing at its own job: \(refusal.message)
        """)
        #expect(refusal.message.contains("nosuch"), """
        the refusal does not repeat the name that was asked for, so a caller with a typo has \
        nothing to compare against what they meant: \(refusal.message)
        """)
        #expect(!refusal.message.contains("not available to this project"), """
        a provider that is not declared ANYWHERE was refused as though a profile were hiding \
        it. "somebody decided you may not use this" and "this does not exist" have different \
        fixes, and telling a user to look at their profiles when the row was never written is \
        the more expensive of the two mistakes: \(refusal.message)
        """)
        #expect(!refusal.message.contains(Self.absent.name), """
        a credential was resolved for a provider that does not exist: \(refusal.message)
        """)
        #expect(control.calls.isEmpty)
    }

    @Test func `refuses an interactive dispatch to a model, rather than leaving it unspecified`()
        async throws
    {
        // Clause 8 puts interactive out of this bite: no `awaiting_input`, no
        // send, no reply, no finish. Nothing said what happens when somebody
        // asks anyway, and unspecified here has a specific bad shape — a
        // one-shot request is sent, the caller is handed a live-looking
        // identifier, and they wait for a turn that is never coming.
        let runnable = Configuration(backends: ["helper": Self.helper],
                                     providers: ["omlx": Provider(baseURL: Self.nowhere)])
        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(runnable)
                .dispatch(task: "summarise the release notes", backend: "omlx/qwen",
                          workspace: .unconfined, interactive: true)
        }
        let refusal = try #require(failure)

        #expect(refusal.kind == "refused", """
        asking a model for a conversation is a thing this build cannot do, not a thing that \
        went wrong while doing it: \(refusal.message)
        """)
        #expect(refusal.message.contains("omlx/qwen"), """
        the refusal does not name what was asked for: \(refusal.message)
        """)
        #expect(!refusal.message.contains("no such backend"), """
        an interactive dispatch to a DECLARED model came back as an unknown backend, which \
        sends the caller to check a name that was right: \(refusal.message)
        """)
        #expect(control.calls.isEmpty)
    }

    @Test func `never hands a model to the process seam`() async {
        // There is nothing to spawn: a provider row has a host, a dialect and a
        // pointer to a credential, and no executable and no argv anywhere in it.
        // A spawn here would mean the relay branch went to the guardian, and the
        // user would be handed whatever `/bin/sh` made of a model name.
        let runnable = Configuration(backends: ["helper": Self.helper],
                                     providers: ["omlx": Provider(baseURL: Self.nowhere)])
        do {
            let id = try await dispatcher(runnable)
                .dispatch(task: "summarise the release notes", backend: "omlx/qwen",
                          workspace: .unconfined)
            #expect(!id.value.isEmpty, "an admitted dispatch is named by an identifier")
        } catch {
            Issue.record("""
            a declared, unmasked model needing no credential is not nameable at all: \(error). \
            `visibleCLIBackends()` still excludes endpoints, so `provider/model` reaches the \
            unknown-backend refusal rather than the relay.
            """)
        }

        #expect(control.calls.isEmpty, """
        a model backend reached the process seam. There is no process image in a provider row, \
        so anything spawned here was assembled out of a name.
        """)
    }
}
