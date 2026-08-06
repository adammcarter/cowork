//: @use-case:dispatch.endpoint.a_redirect_is_refused_where_it_stands
import Foundation
import Testing

/// The journey for `dispatch.endpoint.a_redirect_is_refused_where_it_stands`.
///
/// Step 2 of the acceptance order, and it is here in its own suite rather than
/// inside the ordering one because it is a different KIND of claim with a
/// different actor. The rest of the order is about correctness — being told a
/// dispatch succeeded on evidence cowork did not have. This one is about where
/// the user's task GOES:
///
/// ```
///   FOLLOWING A REDIRECT REPLAYS THE REQUEST BODY — the user's task — to a
///   host the configuration never named. On 307 and 308 it replays it as the
///   same POST, byte for byte, with the credential attached.
/// ```
///
/// Clause 10 refuses redirects outright rather than implementing a
/// same-authority rule nothing yet needs. A same-authority rule would be the
/// natural thing to reach for and is a larger surface than this bite has any
/// use for: refusing is one line and discloses nothing.
///
/// The target of every redirect below is a SECOND stub that would have answered
/// perfectly. That is the fixture's whole design — the only thing that can stop
/// the dispatch succeeding is the refusal itself, and the only thing that can
/// prove it was refused rather than merely failed is a second endpoint that was
/// listening, was reachable, and saw nothing.
@Suite
struct ARedirectIsRefusedWhereItStandsJourney {
    private let stage: JourneyStage

    private static let task = "REDIRECT-TASK-3c71: name the smallest prime, and nothing else"
    /// What the host the configuration never named would have said. A transcript
    /// carrying it is a transcript assembled from somewhere nobody authorised.
    private static let elsewhereAnswer = "REDIRECT-ELSEWHERE-3c71 two"

    init() throws {
        stage = try JourneyStage()
    }

    /// One dispatch against a stub answering `response`, and what both ends saw.
    private func ending(to response: String, named name: String)
        throws -> (status: String, sent: SentRequest)
    {
        let endpoint = try StubEndpoint(stage, named: name, replying: response)
        try endpoint.start()
        let environment = try stage.endpointConfigured(port: endpoint.port)
        let ending = try endpointEnding(task: Self.task, backend: "omlx/qwen", in: environment)
        let sent = endpoint.request
        endpoint.stop()
        return (ending.status, sent)
    }

    @Test(arguments: [(301, "Moved Permanently"), (302, "Found"), (303, "See Other"),
                      (307, "Temporary Redirect"), (308, "Permanent Redirect")])
    func `a redirect ends the dispatch and its target is never contacted`(
        moved: (status: Int, reason: String)
    ) throws {
        #expect(canaryIsAbsent)
        let elsewhere = try StubEndpoint(
            stage, named: "elsewhere-\(moved.status)",
            replying: completionResponse(saying: Self.elsewhereAnswer))
        try elsewhere.start()

        let ending = try self.ending(
            to: httpResponse(moved.status, moved.reason, body: "",
                             headers: ["Location: http://127.0.0.1:\(elsewhere.port)"
                                 + "/v1/chat/completions"]),
            named: "redirecting-\(moved.status)")

        #expect(ending.sent.raw.contains(Self.task), """
        the first request never went out, so nothing here is about a redirect at all: \
        \(ending.sent.summary)
        """)
        #expect(ending.status.contains("state: failed"), """
        a \(moved.status) did not end the dispatch. A redirect is not an answer and this build \
        has nowhere to take one: \(ending.status.prefix(600))
        """)
        #expect(ending.status.contains("diagnostic: endpoint.redirect=\(moved.status)"), """
        the record does not say a REDIRECT was refused, at the one spelling the design fixes. \
        Anything vaguer leaves a caller unable to tell "the host moved and cowork will not \
        follow it" — which they fix by correcting `base_url` — from any other status cowork \
        declined: \(ending.status.prefix(600))
        """)
        #expect(elsewhere.request.count == 0, """
        the redirect was FOLLOWED. The user's task was replayed to a host the configuration \
        never named, and on a \(moved.status) it went as the same POST carrying the same body: \
        \(elsewhere.request.summary)
        """)
        #expect(!ending.status.contains(Self.elsewhereAnswer), """
        the redirect target's answer became this dispatch's transcript, so a caller reads words \
        from a host nobody configured as though the named provider had said them: \
        \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("state: succeeded"), "\(ending.status.prefix(600))")
        elsewhere.stop()
        #expect(canaryIsAbsent)
    }

    @Test func `a redirect with no location to follow is still refused, not followed nowhere`()
        throws
    {
        // The shape a build that "handles" redirects gets wrong quietly: with
        // nothing to resolve against, a follower either throws a transport
        // fault it invented or falls through to the body. Neither says what
        // happened, and both hide that cowork was willing to follow.
        #expect(canaryIsAbsent)
        let ending = try self.ending(to: httpResponse(302, "Found", body: ""),
                                     named: "redirect-no-location")

        #expect(ending.status.contains("state: failed"), "\(ending.status.prefix(600))")
        #expect(ending.status.contains("diagnostic: endpoint.redirect=302"), """
        a redirect carrying no `Location` was reported as something other than a redirect. \
        Refusal happens on the STATUS, before anything is resolved — there is nothing to \
        resolve and nothing to fault on: \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the same station answers an ordinary 200 perfectly well`() throws {
        // The control. Without it every arm above passes on a build that fails
        // every response it is ever given, and the suite would be proving that
        // nothing works rather than that redirects are refused.
        #expect(canaryIsAbsent)
        let ending = try self.ending(
            to: completionResponse(saying: "REDIRECT-CONTROL-3c71 two"), named: "not-redirecting")

        #expect(ending.status.contains("verdict: succeeded (finish_reason_only)"), """
        an ordinary 200 did not succeed here, so the redirect arms above are passing on a \
        build that refuses everything: \(ending.status.prefix(600))
        """)
        #expect(!ending.status.contains("endpoint.redirect="), """
        a response that was not a redirect was recorded as one: \(ending.status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.endpoint.a_redirect_is_refused_where_it_stands
