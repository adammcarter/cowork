@testable import CoworkKit
import Foundation
import Testing

/// What a workspace grant actually bought, said out loud.
///
/// ADR 014 clause 10 decides that the grant is OBSERVABLE: a caller reads back
/// not only the directory but the semantics that directory carries. The two are
/// not the same fact, and until this suite existed cowork reported only the
/// first — which reads as containment, while ADR 014 clause 3 says in as many
/// words that it is not one.
///
/// **The endpoint half is deliberately absent, and its absence is asserted.**
/// ADR 014 clause 5 gives an endpoint grant `tool_confined` semantics, resting
/// on ADR 010's file tools, which are not built. `AGrantSaysWhatItBoughtJourney`
/// drove the real binary and found an endpoint dispatch naming a workspace
/// refused outright. So a `tool_confined` value would describe a boundary
/// nothing enforces, on a record no dispatch can produce.
///
/// Deliberately NOT tested here either: that an absent grant is called
/// `unconfined_same_uid`, as clause 4 asks. `NoDirectoryActionWasAppliedJourney`
/// decided the opposite and gave its reasons — `unconfined` describes an
/// AUTHORITY cowork never granted, and `none applied` is the narrower true
/// thing. That argument is better than the clause it deviates from, and the
/// clause is what should move.
@Suite
struct WhatAGrantActuallyBoughtTests {
    private let records = InMemoryDispatchRecords()
    private let status: Status

    init() {
        status = Status(records: records)
    }

    private let grant = ResolvedWorkspace(
        path: "/w", identity: FileIdentity(device: 1, inode: 2))

    private func recorded(
        route: DispatchRoute,
        workspace: ResolvedWorkspace?
    ) throws -> DispatchStatus {
        let id = DispatchID()
        try records.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                         workspace: workspace, route: route))
        return try status.of(id)
    }

    private func semantics(in text: String) -> String? {
        text.split(separator: "\n")
            .first { $0.hasPrefix("workspace-semantics:") }
            .map(String.init)
    }

    // MARK: What a local grant bought

    @Test func `a directory a cli worker may walk out of is named as such`() throws {
        let reported = try recorded(route: .exactCLI, workspace: grant).rendered(after: nil)

        #expect(reported.contains("workspace: /w"), "the path is still there")
        #expect(reported.contains("workspace-semantics: cwd_only"),
                "and what it bought: a starting directory, not a boundary")
    }

    @Test func `a model on a cli row does not make it an endpoint`() throws {
        // `modelCLI` names a [cli.*] row that declares model_args. It runs a
        // LOCAL process, so its grant is the weaker kind — and a derivation
        // keyed off "has a model" rather than off the transport would get this
        // backwards and promise confinement that nothing enforces.
        let reported = try recorded(
            route: .modelCLI(row: "zen", model: "big"), workspace: grant).rendered(after: nil)

        #expect(reported.contains("workspace-semantics: cwd_only"),
                "a local worker's grant is a starting directory whatever it runs")
    }

    // MARK: Where nothing was granted, nothing is claimed

    @Test func `no grant claims no semantics on any route`() throws {
        for route in [DispatchRoute.exactCLI,
                      .modelCLI(row: "zen", model: "big"),
                      .provider(name: "omlx", model: "small"),
                      .unrecorded] {
            let reported = try recorded(route: route, workspace: nil).rendered(after: nil)

            #expect(reported.contains("workspace: none applied"),
                    "the existing line is untouched")
            #expect(semantics(in: reported) == nil,
                    "and no semantics line invents a boundary nobody drew")
        }
    }

    @Test func `a record from before routes were stored says nothing`() throws {
        // `unrecorded` is what bytes written before routes existed say about
        // themselves. The grant is real; which transport consumed it is not
        // recoverable, and a guess would be indistinguishable from a fact.
        let reported = try recorded(route: .unrecorded, workspace: grant).rendered(after: nil)

        #expect(reported.contains("workspace: /w"), "the path it does know")
        #expect(semantics(in: reported) == nil, "and silence about the part it does not")
    }

    // MARK: The boundary that is not built is not named

    @Test func `an endpoint route is never given a word about confinement`() throws {
        // ADR 014 clause 5 would call this `tool_confined`, resting on ADR 010's
        // file tools. They do not exist, and the shipped binary refuses an
        // endpoint dispatch that names a workspace at all — so this record shape
        // is unreachable in practice and the value would be a promise nothing
        // keeps. Asserted rather than left to a reader to notice.
        let reported = try recorded(
            route: .provider(name: "omlx", model: "small"), workspace: grant)
            .rendered(after: nil)

        #expect(reported.contains("workspace: /w"), "the record still renders")
        #expect(semantics(in: reported) == nil, """
        an endpoint dispatch was told its grant bought something. Nothing enforces a boundary \
        for an endpoint in this build — ADR 010's tools are unbuilt and the binary refuses the \
        dispatch outright — so any word here is a claim cowork cannot stand behind.
        """)
    }
}
