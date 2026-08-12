//: @use-case:catalogue.narrowing_narrows_the_contact_and_not_just_the_answer
//: @use-case:end catalogue.narrowing_narrows_the_contact_and_not_just_the_answer
import Foundation
import Testing

/// `catalogue(backend:)` narrows BEFORE anything is contacted, and the proof is
/// a listener that was up, was reachable, and saw nothing.
///
/// ```
///   catalogue(backend: "nvidia")   one connection, to nvidia. omlx untouched
///   catalogue(backend: "claude")   a CLI row. NOTHING is contacted
///   catalogue(backend: "typo")     refused against the closed vocabulary,
///                                  and still nothing is contacted
/// ```
///
/// **`Capabilities.rendered` builds every row and then filters**, which is
/// harmless while a row is a look at a file and is not harmless at all once
/// building a row opens a socket: an unrelated endpoint would then observe — and
/// be able to delay — a call about a different backend. So the narrowing has to
/// move in front of the work, and the only thing that can settle where it sits
/// is a second stub whose request log is empty afterwards.
///
/// The unnarrowed control is not decoration. Without it every arm here passes on
/// a build that contacts nothing at all.
@Suite
struct NarrowingACatalogueHappensBeforeTheNetworkJourney {
    private let stage: JourneyStage
    /// The one that must be reached when it is named.
    private let named: StubEndpoint
    /// The neighbour that must not be, whatever the caller asked about. It
    /// serves up to two connections so a SECOND request would be visible in its
    /// log rather than met by a refusal and lost.
    private let neighbour: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        named = try StubEndpoint(stage, named: "nvidia-listing",
                                 replying: modelsResponse(rawIDs: ["01-ai/yi-large"]),
                                 servingUpTo: 2)
        try named.start()
        neighbour = try StubEndpoint(stage, named: "omlx-listing",
                                     replying: modelsResponse(rawIDs: ["omlx/ornith"]),
                                     servingUpTo: 2)
        try neighbour.start()
    }

    private func station() throws -> [String: String] {
        try stage.catalogueConfigured(
            stage.providerRow("nvidia", port: named.port)
                + stage.providerRow("omlx", port: neighbour.port))
    }

    /// Both listeners bound and neither yet contacted. Asserted at the top of
    /// every arm, because an empty request log on a stub that never started
    /// reads exactly like a request that was never sent.
    private func bothListening() {
        #expect(named.isUp, "\(named.trouble)")
        #expect(neighbour.isUp, "\(neighbour.trouble)")
    }

    @Test func `contacts every endpoint when it was not narrowed`() throws {
        // The control. Without it the three arms below are all satisfied by a
        // build that opens no sockets at all.
        #expect(canaryIsAbsent)
        bothListening()

        let answer = try catalogueAnswer(from: try station())

        #expect(answer.row("nvidia")?.listing == "catalogue", "\(answer.raw.prefix(600))")
        #expect(answer.row("omlx")?.listing == "catalogue", "\(answer.raw.prefix(600))")
        #expect(named.request.count == 1, "\(named.request.summary)")
        #expect(neighbour.request.count == 1, "\(neighbour.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `opens one connection when one backend is named`() throws {
        #expect(canaryIsAbsent)
        bothListening()

        let answer = try catalogueAnswer(from: try station(), backend: "nvidia")

        #expect(answer.backends == ["nvidia"], """
        a narrowed answer carries one row and no neighbours: \(answer.raw.prefix(600))
        """)
        #expect(answer.row("nvidia")?.listing == "catalogue", "\(answer.raw.prefix(600))")
        #expect(named.request.count == 1, """
        \(named.request.count) requests reached the one endpoint that was asked about: \
        \(named.request.summary)
        """)
        #expect(neighbour.received.isEmpty, """
        a call about `nvidia` contacted `omlx`. Building every row and then filtering is a way \
        for an unrelated endpoint to observe — and delay — a call that was never about it: \
        \(neighbour.received.prefix(400))
        """)
        #expect(neighbour.isUp, """
        the neighbour's connection was consumed, so something reached it and said nothing. A \
        connection opened is a disclosure the narrowing was supposed to come before.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `contacts nothing when the backend named is a CLI row`() throws {
        #expect(canaryIsAbsent)
        bothListening()

        let answer = try catalogueAnswer(from: try station(), backend: "claude")

        #expect(!answer.isError, """
        a configured backend was refused rather than answered: \(answer.raw.prefix(600))
        """)
        #expect(answer.backends == ["claude"], "\(answer.raw.prefix(600))")
        #expect(answer.row("claude")?.listing == "not_queried", """
        `not_queried` says what COWORK did. Any other word here is a claim about what the CLI \
        can do, which cowork did not ask and cannot know: \(answer.raw.prefix(600))
        """)
        #expect(named.received.isEmpty && neighbour.received.isEmpty, """
        a call about a CLI row opened a socket to an endpoint: \
        \(named.received.prefix(200)) / \(neighbour.received.prefix(200))
        """)
        #expect(named.isUp && neighbour.isUp, "a connection was opened and then abandoned")
        #expect(canaryIsAbsent)
    }

    @Test(arguments: ["typo", "Nvidia", "nvidia ", "", "nvidia/model"])
    func `refuses a name outside the snapshot before contacting anything`(name: String) throws {
        // The near misses too, because those are what a typo actually looks
        // like — and an empty answer for one of them conceals it. The vocabulary
        // is the CONFIGURATION, which is closed: a name outside it cannot mean
        // "none yet", only "the caller asked about something that does not
        // exist".
        #expect(canaryIsAbsent)
        bothListening()

        let answer = try catalogueAnswer(from: try station(), backend: name)

        #expect(answer.isError, """
        `\(name)` was answered rather than refused: \(answer.raw.prefix(600))
        """)
        #expect(answer.raw.contains("unknownBackend"), """
        refused BY NAME, so a caller can branch without reading English: \(answer.raw.prefix(600))
        """)
        #expect(answer.rows.isEmpty, "\(answer.raw.prefix(600))")
        #expect(named.received.isEmpty && neighbour.received.isEmpty, """
        a name the snapshot does not hold still cost an outbound request: \
        \(named.received.prefix(200)) / \(neighbour.received.prefix(200))
        """)
        #expect(named.isUp && neighbour.isUp, "a connection was opened for a refused name")
        #expect(canaryIsAbsent)
    }

    @Test(arguments: ["backends", "Backend", "backend_id", "provider", "cursor"])
    func `refuses a key it does not declare before contacting anything`(stray: String) throws {
        // This row's fourth promise, and the only one whose cost is paid by
        // somebody who did nothing wrong on purpose. The arms above all send a
        // key the tool reads; this one sends a key it does not, spelled the way
        // a caller MEANS `backend` — and sends no `backend` beside it, because
        // that is what the mistake actually looks like.
        //
        // The refusal is only half of it. A build that passed silently over the
        // stray key would not merely mislead: `backend` is then absent, the call
        // is UNNARROWED, and every configured endpoint is contacted on behalf of
        // a caller who was trying to narrow. So the two request logs are what
        // distinguishes a key that was read from one that was dropped — the
        // answer's text alone cannot tell those apart.
        #expect(canaryIsAbsent)
        bothListening()

        let answer = try catalogueAnswer(from: try station(), arguments: [stray: "nvidia"])

        #expect(answer.isError, """
        `\(stray)` was passed over rather than refused, so a caller who asked to narrow the \
        contact was answered about every configured endpoint instead: \(answer.raw.prefix(600))
        """)
        #expect(answer.raw.contains(stray), """
        refused BY NAME, so a caller learns WHICH key was not read rather than only that \
        something was wrong: \(answer.raw.prefix(600))
        """)
        #expect(answer.rows.isEmpty, "\(answer.raw.prefix(600))")
        #expect(named.received.isEmpty && neighbour.received.isEmpty, """
        an undeclared key cost outbound requests. A caller who misspelled the one argument this \
        tool reads had every configured host told the question was asked: \
        \(named.received.prefix(200)) / \(neighbour.received.prefix(200))
        """)
        #expect(named.isUp && neighbour.isUp, "a connection was opened for a refused call")
        #expect(canaryIsAbsent)
    }
}
