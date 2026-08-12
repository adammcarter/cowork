//: @use-case:dispatch.profiles.a_profile_keeps_up_with_the_models_a_provider_serves
//: @use-case:end dispatch.profiles.a_profile_keeps_up_with_the_models_a_provider_serves
//: @use-case:dispatch.profiles.a_project_asking_for_nothing_receives_nothing
//: @use-case:end dispatch.profiles.a_project_asking_for_nothing_receives_nothing
//: @use-case:dispatch.profiles.a_typo_fails_loudly_and_an_outage_does_not
//: @use-case:end dispatch.profiles.a_typo_fails_loudly_and_an_outage_does_not
//: @use-case:dispatch.profiles.selecting_several_is_union_and_never_an_order
//: @use-case:end dispatch.profiles.selecting_several_is_union_and_never_an_order
@testable import CoworkKit
import Foundation
import Testing

/// Profiles: global allow-lists a project selects to narrow what it can reach.
///
/// ADR 012. A profile is defined only in trusted global configuration and a
/// project only *selects* — so selecting can hide a backend and can never
/// introduce one. The visible set is the deduplicated union of the selected
/// members; absent selection means all, and an explicit empty selection means
/// none.
@Suite
struct ProfileTests {

    /// Two CLI agents, one provider serving two models, one serving none.
    private let catalogue = BackendCatalogue(
        cli: ["opencode", "claude"],
        providers: ["omlx", "anthropic"],
        discovered: ["omlx": ["Ornith-1.0-9B-4bit", "Ornith-1.0-30B"]]
    )

    private let local = Profile(name: "local", members: [.cli("opencode"), .provider("omlx")])
    private let hosted = Profile(name: "hosted", members: [.cli("claude")])

    private func visible(
        _ selection: ProfileSelection,
        from profiles: [Profile]? = nil
    ) throws -> Set<VisibleBackend> {
        try ProfileResolution.visibleBackends(selecting: selection,
                                              from: profiles ?? [local, hosted],
                                              of: catalogue)
    }

    // MARK: Absent, empty, and selected are three different things — clause 4

    @Test func `no selection makes every globally configured backend visible`() throws {
        // ADR 005 clause 9: the parser does not collapse a missing key into a
        // default, and this is the meaning of the missing one.
        #expect(try visible(.absent) == Set([
            VisibleBackend(.cli("opencode")),
            VisibleBackend(.cli("claude")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-30B")),
        ]))
    }

    @Test func `an explicit empty selection exposes nothing`() throws {
        // The load-bearing one, and where the legacy implementation is wrong:
        // `Config.mask` returns every provider when the selection is empty
        // (`guard !names.isEmpty else { return providers }`), so a project
        // asking for nothing silently receives everything the user configured.
        // ADR 012 clause 4 and ADR 005 clause 9 both say the opposite.
        #expect(try visible(.selecting([])).isEmpty)
    }

    /// THE SAME CLAIM, ASKED OF THE LAYER A CALLER ACTUALLY REACHES.
    ///
    /// The arm above calls `ProfileResolution.visibleBackends` directly, and
    /// that function is not where this rule can be lost. Between a caller and
    /// it sits `Configuration.resolvedVisibility()`, a gate deciding whether
    /// the resolver is consulted AT ALL — and `nil` from that gate does not
    /// mean "nothing is visible", it means "no selection was made, so
    /// everything is". The two answers a project can receive are `Set()` and
    /// `nil`, and they are opposites.
    ///
    /// So the legacy defect has a second home. Reinstating it as
    /// `guard case .selecting(let names) = selection, !names.isEmpty` makes an
    /// explicitly empty selection indistinguishable from no selection, and the
    /// arm above cannot see it: the resolver it calls is still perfectly
    /// correct and is simply never asked.
    ///
    /// **This is a unit proof and cannot yet be a journey, which is a fact
    /// about the product rather than about the test.** Nothing in `Sources/`
    /// ever constructs a `Configuration` with a selection other than `.absent`
    /// — the project-file reading that would set one is an unimplemented gap.
    /// Until it lands, no tool call can put a running server into this state.
    /// It is still worth pinning: this gate is what that reader will switch on
    /// the day it is written, and the defect it guards is one this project has
    /// already shipped once.
    @Test func `an explicit empty selection exposes nothing through the gate a caller reaches`()
        throws
    {
        let asked = Configuration(backends: ["opencode": Self.admitted,
                                             "claude": Self.admitted],
                                  providers: ["omlx": Provider(baseURL: "http://127.0.0.1:8062")],
                                  profiles: [local, hosted],
                                  selection: .selecting([]))

        let cli = try asked.visibleCLIBackends()

        #expect(cli != nil, """
        an explicitly empty selection answered `nil`, which is the word for NO SELECTION AT \
        ALL — so a project that asked for nothing is told it may name everything the user \
        configured. That is the legacy defect exactly, one layer above the resolver that \
        refuses it correctly.
        """)
        #expect(cli == Set<String>(), """
        a project asking for nothing receives nothing: \(cli.map { "\($0)" } ?? "nil")
        """)
        #expect(try asked.visibleModels() == Set<String>(), "and no models either")

        // The control, and it is what stops the assertions above being
        // satisfied by a build that answers `Set()` to everything: saying
        // nothing is a different question with a different answer.
        let silent = Configuration(backends: ["opencode": Self.admitted,
                                              "claude": Self.admitted],
                                   providers: ["omlx": Provider(baseURL: "http://127.0.0.1:8062")],
                                   profiles: [local, hosted],
                                   selection: .absent)
        #expect(try silent.visibleCLIBackends() == nil, """
        a project that made no selection must be told `nil` — every configured row is nameable. \
        Collapsing that into an empty set would hide rows nobody asked to hide.
        """)
    }

    /// A minimal admitted row: this suite is about which backends are VISIBLE,
    /// and nothing here reads anything else off a descriptor.
    private static let admitted = Descriptor(executable: "/bin/sh",
                                             arguments: ["{task}"],
                                             taskDelivery: .argv)

    @Test func `selecting a profile narrows the set and never widens it`() throws {
        let narrowed = try visible(.selecting(["hosted"]))

        #expect(narrowed == Set([VisibleBackend(.cli("claude"))]))
        #expect(narrowed.isSubset(of: try visible(.absent)),
                "clause 4: selecting narrows the global set; it can never reach past it")
    }

    @Test func `an unavailable exact model is reported without widening what can be reached`() throws {
        // Clause 4 and clause 8 pull against each other here, and the naive
        // reading of "never widens" is false: an exact selector for a model the
        // server has not loaded produces an entry that an absent selection
        // never would, because clause 8 requires it be *reported* rather than
        // dropped. So "never widens" is a claim about what can be REACHED —
        // and every reachable member of a selection is inside the global set.
        let profile = Profile(name: "big",
                              members: [.model(provider: "omlx", model: "Ornith-1.0-70B")])
        let narrowed = try visible(.selecting(["big"]), from: [profile])
        let everything = try visible(.absent)

        #expect(!narrowed.isSubset(of: everything),
                "the unavailable entry is genuinely new — reported, not silently dropped")
        #expect(narrowed.filter { $0.availability == .available }.isSubset(of: everything),
                "but nothing reachable appears that the global set did not already hold")
        #expect(everything.allSatisfy { $0.availability == .available },
                "an absent selection can only offer what actually answered")
    }

    // MARK: Union, not order and not weight — clauses 3 and 5

    @Test func `selecting two profiles produces their union`() throws {
        #expect(try visible(.selecting(["local", "hosted"])) == Set([
            VisibleBackend(.cli("opencode")),
            VisibleBackend(.cli("claude")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-30B")),
        ]))
    }

    @Test func `a backend named by two selected profiles appears once`() throws {
        let overlapping = [Profile(name: "a", members: [.cli("opencode"), .cli("claude")]),
                           Profile(name: "b", members: [.cli("opencode")])]

        #expect(try visible(.selecting(["a", "b"]), from: overlapping) == Set([
            VisibleBackend(.cli("opencode")),
            VisibleBackend(.cli("claude")),
        ]))
    }

    @Test func `the same profile named twice is refused rather than counted`() {
        // Clause 3: profile names are a set. Accepting a duplicate would invite
        // the reading that naming something twice gives it weight — and a
        // profile is an allow-list, never a ranking.
        #expect(throws: ProfileResolution.Invalid.duplicateProfileSelected("local")) {
            try visible(.selecting(["local", "local"]))
        }
    }

    @Test func `two profiles declared under one name are refused rather than resolved`() {
        // Found by review. Refusing a duplicate *selection* is not enough: two
        // declarations of one name make the profile a project gets depend on
        // where it sits in the file, which is a silent answer to a question
        // nobody meant to ask (ADR 005 clause 2).
        let colliding = [Profile(name: "local", members: [.cli("opencode")]),
                         Profile(name: "local", members: [.cli("claude")])]

        #expect(throws: ProfileResolution.Invalid.duplicateProfileDeclared("local")) {
            try visible(.selecting(["local"]), from: colliding)
        }
    }

    @Test func `a duplicate declaration is refused even when nobody selects it`() {
        let colliding = [hosted,
                         Profile(name: "local", members: [.cli("opencode")]),
                         Profile(name: "local", members: [.cli("claude")])]

        #expect(throws: ProfileResolution.Invalid.duplicateProfileDeclared("local")) {
            try visible(.selecting(["hosted"]), from: colliding)
        }
    }

    @Test(arguments: [
        [BackendSelector.cli("opencode"), .cli("claude"), .provider("omlx")],
        [BackendSelector.provider("omlx"), .cli("opencode"), .cli("claude")],
        [BackendSelector.cli("claude"), .provider("omlx"), .cli("opencode")],
    ])
    func `member order carries no routing meaning`(members: [BackendSelector]) throws {
        // Clause 5: cowork never tries the first available member, falls back,
        // balances, or recommends. Every ordering must therefore mean the same
        // thing — and declaring members as a list rather than a set is what
        // makes that a claim a test can actually falsify.
        let profile = Profile(name: "any", members: members)

        #expect(try visible(.selecting(["any"]), from: [profile]) == Set([
            VisibleBackend(.cli("opencode")),
            VisibleBackend(.cli("claude")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-30B")),
        ]))
    }

    // MARK: What a member may select — clause 2

    @Test func `a profile selects an exact CLI backend`() throws {
        let profile = Profile(name: "one", members: [.cli("opencode")])

        #expect(try visible(.selecting(["one"]), from: [profile])
            == Set([VisibleBackend(.cli("opencode"))]))
    }

    @Test func `a profile selecting a whole provider includes every model discovered from it`() throws {
        let profile = Profile(name: "omlx-only", members: [.provider("omlx")])

        #expect(try visible(.selecting(["omlx-only"]), from: [profile]) == Set([
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")),
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-30B")),
        ]))
    }

    @Test func `a new model on an included provider becomes visible without editing the profile`() throws {
        // Straight from ADR 012's own confirmation clause: provider membership
        // is dynamic, so a profile is written once and keeps up with the server.
        let profile = Profile(name: "omlx-only", members: [.provider("omlx")])
        let grown = BackendCatalogue(cli: catalogue.cli, providers: catalogue.providers,
                                     discovered: ["omlx": ["Ornith-1.0-9B-4bit",
                                                           "Ornith-1.0-30B", "Ornith-2.0"]])

        let set = try ProfileResolution.visibleBackends(selecting: .selecting(["omlx-only"]),
                                                        from: [profile], of: grown)

        #expect(set.contains(VisibleBackend(.model(provider: "omlx", model: "Ornith-2.0"))))
    }

    @Test func `a profile selects one exact model without its siblings`() throws {
        let profile = Profile(name: "small",
                              members: [.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")])

        #expect(try visible(.selecting(["small"]), from: [profile]) == Set([
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-9B-4bit")),
        ]), "selecting a model is not selecting its provider")
    }

    // MARK: Static mistakes fail; live absence does not — clause 8

    @Test func `an unknown selected profile is refused rather than masking everything`() {
        // A typo must not quietly resolve to an empty world — nor, as the
        // legacy code would have it, to the full one.
        #expect(throws: ProfileResolution.Invalid.unknownProfileSelected("lcoal")) {
            try visible(.selecting(["lcoal"]))
        }
    }

    @Test func `a profile naming a CLI backend that is not configured is refused`() {
        let broken = [Profile(name: "typo", members: [.cli("opencde")])]

        #expect(throws: ProfileResolution.Invalid.unknownCLIBackend(profile: "typo",
                                                                   named: "opencde")) {
            try visible(.selecting(["typo"]), from: broken)
        }
    }

    @Test(arguments: [
        BackendSelector.provider("anthropc"),
        BackendSelector.model(provider: "anthropc", model: "claude-opus-5"),
    ])
    func `a profile naming an undeclared provider is refused`(member: BackendSelector) {
        let broken = [Profile(name: "typo", members: [member])]

        #expect(throws: ProfileResolution.Invalid.undeclaredProvider(profile: "typo",
                                                                    named: "anthropc")) {
            try visible(.selecting(["typo"]), from: broken)
        }
    }

    @Test func `a declared but unselected profile is still validated`() {
        // The legacy loader's good idea, kept: a typo in a profile nobody has
        // selected yet is still a typo. Finding it the day some future project
        // happens to name that profile makes it that project's mysterious
        // problem rather than this configuration's obvious one.
        let profiles = [local, Profile(name: "broken", members: [.cli("nonesuch")])]

        #expect(throws: ProfileResolution.Invalid.unknownCLIBackend(profile: "broken",
                                                                   named: "nonesuch")) {
            try visible(.selecting(["local"]), from: profiles)
        }
    }

    @Test func `an exact model that is not currently discovered is reported unavailable, not dropped`() throws {
        // Clause 8's other half. The row is statically valid — the provider is
        // declared — so silently dropping it would turn "the server has not
        // loaded that model" into "you never configured it", which are
        // different problems with different fixes.
        let profile = Profile(name: "big",
                              members: [.model(provider: "omlx", model: "Ornith-1.0-70B")])

        #expect(try visible(.selecting(["big"]), from: [profile]) == Set([
            VisibleBackend(.model(provider: "omlx", model: "Ornith-1.0-70B"),
                           availability: .notCurrentlyDiscovered),
        ]))
    }

    @Test func `a provider with nothing discovered stays valid and contributes nothing`() throws {
        // An unreachable or empty provider is a live fact, never a
        // configuration error (ADR 005 clause 4). Nothing is dropped here
        // because nothing is known: a provider selector names no model itself.
        let profile = Profile(name: "hosted-endpoint", members: [.provider("anthropic")])

        #expect(try visible(.selecting(["hosted-endpoint"]), from: [profile]).isEmpty)
    }
}
