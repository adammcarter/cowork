import Foundation
import Testing

/// The request `catalogue` says it sends, asserted on the bytes that reached a
/// listener rather than on the answer that came back.
///
/// ```
///   GET /v1/models HTTP/1.1               the method, and the exact path
///   Authorization: Bearer <credential>    ONLY where the row declares one
///   <no body>                             nothing to send
///   no Content-Type, no chat payload      this is not the chat relay
/// ```
///
/// **Every one of these is asserted, and that is the design of the row.** A
/// journey that only checked "something arrived" would be passed by a build that
/// sent a POST to `/v1/chat/completions` carrying the user's task — which is the
/// transport this tool sits beside and the one mistake an extraction makes. So
/// the request line is compared whole, the body must be empty, and the headers
/// the chat request carries must be absent by name.
@Suite
struct ACatalogueRequestIsAGetAndNothingElseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let ids = ["red/one", "red/two"]

    /// Two endpoints in one station: one declaring a credential and one
    /// declaring none. `Authorization` must be present on exactly one of them,
    /// and a station holding only the first could not tell "sent where declared"
    /// from "sent always".
    private func station() throws -> (environment: [String: String],
                                      guarded: StubEndpoint, open: StubEndpoint)
    {
        let guarded = try StubEndpoint(stage, named: "guarded-listing",
                                       replying: modelsResponse(rawIDs: Self.ids))
        try guarded.start()
        let open = try StubEndpoint(stage, named: "open-listing",
                                    replying: modelsResponse(rawIDs: Self.ids))
        try open.start()
        var environment = try stage.catalogueConfigured(
            stage.providerRow("guarded", port: guarded.port,
                              credential: "env:\(catalogueCredentialName)")
                + stage.providerRow("open", port: open.port))
        environment[catalogueCredentialName] = catalogueSecret
        return (environment, guarded, open)
    }

    @Test func `asks for the models path with GET and sends no body`() throws {
        #expect(canaryIsAbsent)
        let station = try station()
        defer { station.guarded.stop(); station.open.stop() }

        _ = try catalogueAnswer(from: station.environment)
        let request = station.open.request

        #expect(request.count == 1, """
        \(request.count) requests reached one endpoint for one call. A retry puts the same \
        question on the wire twice and a second connection is a second disclosure: \
        \(request.summary)
        """)
        #expect(request.requestLine == "GET /v1/models HTTP/1.1", """
        the request line is `\(request.requestLine)`. A POST — or a path composed any other way \
        — is a different question asked of a different resource, and a journey that accepted it \
        would pass on a build that sent the chat payload here: \(request.summary)
        """)
        #expect(request.body.isEmpty, """
        a GET for a listing carries nothing to send, and a body here is a chat payload wearing \
        a listing's clothes: \(request.summary)
        """)
        #expect(request["Content-Type"] == nil, """
        `Content-Type: \(request["Content-Type"] ?? "")` describes a body this request does not \
        have: \(request.summary)
        """)
        #expect(request.json == nil, "\(request.summary)")
        #expect(!request.raw.contains("chat/completions"), """
        the catalogue reached the CHAT resource: \(request.summary)
        """)
        #expect(!request.raw.contains("messages"), """
        a chat payload travelled on a request that exists to ask what a provider offers: \
        \(request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `carries Authorization only where the row declares a credential`() throws {
        #expect(canaryIsAbsent)
        let station = try station()
        defer { station.guarded.stop(); station.open.stop() }

        _ = try catalogueAnswer(from: station.environment)

        #expect(station.guarded.request["Authorization"] == "Bearer \(catalogueSecret)", """
        the declared credential did not travel as `Authorization: Bearer <value>`. It went as \
        `\(station.guarded.request["Authorization"] ?? "no Authorization header at all")`, and a \
        secret that reached the wire by another route is a secret in a URL or a body: \
        \(station.guarded.request.summary)
        """)
        #expect(station.open.request["Authorization"] == nil, """
        a row declaring no credential still sent an `Authorization` header. An empty or invented \
        bearer is a credential claim cowork cannot make: \(station.open.request.summary)
        """)
        #expect(!station.open.request.raw.contains(catalogueSecret), """
        one row's credential travelled to the OTHER row's host: \(station.open.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `composes the path without doubling the separator`() throws {
        // A `base_url` is a free string somebody wrote in a file, and the one
        // that ends in a slash is the ordinary case rather than the hostile one.
        // `//v1/models` is a different resource on enough servers to matter.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "trailing-slash",
                                        replying: modelsResponse(rawIDs: Self.ids))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.catalogueConfigured(
            stage.providerRow("slashed", baseURL: "http://127.0.0.1:\(endpoint.port)/"))

        _ = try catalogueAnswer(from: environment)

        #expect(endpoint.request.requestLine == "GET /v1/models HTTP/1.1", """
        a base URL ending in a slash produced `\(endpoint.request.requestLine)`: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}
