//: @use-case:dispatch.profiles.a_grant_that_can_reach_nothing_is_refused_rather_than_silently_empty
import CoworkKit
import Foundation
import Testing

/// **A profile member that this build can only ever expand to nothing is
/// refused where it was written, rather than granted and then found empty.**
///
/// Measured on 2026-08-13: `ProfileResolution.expand(.provider(name))`
/// (`Profile.swift:154-161`) reads `catalogue.discovered`, and
/// `Configuration.resolvedVisibility()` (`Configuration.swift:261`) builds its
/// catalogue with no `discovered:` argument at all, so that map is always
/// empty. A profile writing `providers = ["omlx"]` therefore loads, validates
/// against the declared provider, and grants NOTHING — while `models =
/// ["omlx/qwen"]` beside it works.
///
/// That hole has been recorded honestly for a while, as the `planned` row
/// `dispatch.profiles.a_provider_selector_grants_the_models_that_provider_serves`,
/// and closing it is NOT this slice's job. What IS this slice's job is that
/// wiring the project's selection into the product makes it REACHABLE for the
/// first time: until now no shipped process ever had a selection, so no shipped
/// process ever expanded a member. The first user to write the one line the ADR
/// documents would get a project that can name nothing, with every tool
/// agreeing and nothing anywhere saying why.
///
/// So it fails at LOAD, by name. It cannot mask anything anybody wanted —
/// that configuration already grants nothing — and a refusal naming the profile
/// and the provider is the difference between a five-minute fix and a day spent
/// suspecting the endpoint.
///
/// The control beside it is the whole point: the identical file with a
/// MODEL-level member must load and grant that model. Without it, "refuses a
/// provider member" is indistinguishable from "refuses any profile that
/// mentions a provider", which would take the working spelling down too.
@Suite
struct AGrantThatCanReachNothingIsRefusedTests {

    /// One CLI row, one declared provider, and a profile carrying exactly the
    /// one member line it is given — so the two arms below differ in one word.
    private static func global(granting member: String) -> String {
        """
        [cli.alpha]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:8062/v1"
        kind = "openai_compatible"

        [profile.hosted]
        \(member)
        """
    }

    private func loaded(global: String, project text: String) throws -> Configuration {
        let project = try ProjectDirectory()
        try project.writingProjectFile(text)
        return try Configuration.read(
            source: global,
            project: try ProjectConfiguration.read(projectRoot: project.path))
    }

    @Test func `refuses a selected profile whose only grant is a provider nothing discovered`()
        throws
    {
        do {
            let file = try loaded(global: Self.global(granting: #"providers = ["omlx"]"#),
                                  project: #"profiles = ["hosted"]"#)
            Issue.record("""
                a project selecting `hosted` — whose one member is the whole provider `omlx` — \
                loaded without complaint, and what it may actually name is \
                models=\(String(describing: try? file.visibleModels())) \
                cli=\(String(describing: try? file.visibleCLIBackends())). A grant that can only \
                ever expand to nothing must be refused where it was written; served quietly, it \
                is a project that can reach no backend at all with nothing anywhere saying why
                """)
        } catch {
            #expect(said(error).contains("omlx"), """
                refused without naming the provider, so the reader cannot tell which member of \
                which profile was the problem: \(said(error))
                """)
            #expect(said(error).contains("hosted"), """
                refused without naming the profile it was written in: \(said(error))
                """)
        }
    }

    @Test func `the same file granting an exact model of that provider still loads and grants it`()
        throws
    {
        // THE CONTROL, and it is what keeps the refusal narrow. One line
        // changes — the member is written under `models` instead of
        // `providers` — and the project must come out with that model nameable.
        let file = try loaded(global: Self.global(granting: #"models = ["omlx/qwen"]"#),
                              project: #"profiles = ["hosted"]"#)

        #expect(try file.visibleModels() == ["omlx/qwen"], """
            a profile naming an exact model of a declared provider granted \
            \(String(describing: try? file.visibleModels())) instead. The refusal beside this one \
            has then swallowed the spelling that works, and a user cannot authorise a hosted \
            model at all
            """)
    }
}
//: @use-case:end dispatch.profiles.a_grant_that_can_reach_nothing_is_refused_rather_than_silently_empty
