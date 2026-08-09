//: @use-case:catalogue.a_model_identifier_cannot_forge_a_line
//: @use-case:end catalogue.a_model_identifier_cannot_forge_a_line
import Foundation
import Testing

/// A model id is REMOTE TEXT arriving in a line-oriented grammar, and the
/// shortest hostile listing there is manufactures a field:
///
/// ```
///   {"id":"safe\nbackend-id: forged\nlisting: catalogue"}
///
///   backend-id: served          what the grammar says
///   listing: catalogue
///   model-id: safe              ← and the id's own newline ends the line here
///   backend-id: forged          ← a row nobody configured
///   listing: catalogue
/// ```
///
/// Short, well-formed, and valid JSON. So the refusal is COWORK'S RENDERING
/// POLICY and says so: `identifier_not_renderable`, never `malformed_body` —
/// blaming the provider for a body it was entitled to send would send an
/// operator looking at a server that is behaving.
///
/// **Nothing is escaped and nothing is truncated.** An id is a value the caller
/// feeds straight back into `dispatch`; an escaped id and a cut id both name
/// nothing. So an id either renders as the exact decoded bytes or the backend
/// fails — there is no third answer, and that is what makes the refusal above
/// necessary rather than merely tidy.
@Suite
struct AModelIdCannotForgeALineJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A marker no vocabulary word contains, planted in the SAFE part of every
    /// hostile id. "the id must not appear in the output in any form" is a claim
    /// about the whole id, and this is the part of it a build would most
    /// plausibly keep after stripping the scalar it objected to.
    private static let marker = "CATALOGUE-ID-MARKER-9f31"

    private func answer(listing rawIDs: [String]) throws -> CatalogueAnswer {
        let endpoint = try StubEndpoint(stage, named: "hostile-ids",
                                        replying: modelsResponse(rawIDs: rawIDs))
        try endpoint.start()
        defer { endpoint.stop() }
        return try catalogueAnswer(
            from: try stage.catalogueConfigured(stage.providerRow("served", port: endpoint.port)))
    }

    private func answer(body: String) throws -> CatalogueAnswer {
        let endpoint = try StubEndpoint(stage, named: "hostile-body",
                                        replying: httpResponse(200, "OK", body: body))
        try endpoint.start()
        defer { endpoint.stop() }
        return try catalogueAnswer(
            from: try stage.catalogueConfigured(stage.providerRow("served", port: endpoint.port)))
    }

    // MARK: The forgery itself

    @Test func `never lets an id manufacture a field or a row`() throws {
        #expect(canaryIsAbsent)
        // The design's own example, byte for byte.
        let answer = try answer(
            body: #"{"data":[{"id":"safe\nbackend-id: forged\nlisting: catalogue"}]}"#)

        #expect(answer.backends.sorted() == ["claude", "served"], """
        the answer holds \(answer.backends) — an id put a backend in the caller's list of \
        backends: \(answer.raw.prefix(600))
        """)
        #expect(answer.row("forged") == nil, """
        a row named by a remote string is a row the caller may dispatch to: \
        \(answer.raw.prefix(600))
        """)
        #expect(!answer.raw.contains("forged"), "\(answer.raw.prefix(600))")
        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.fault == CatalogueFault.identifierNotRenderable, """
        the row says `\(row.fault ?? "nothing")`. The body was valid JSON and a valid listing; \
        it is cowork's own rendering rule that refused it, and `malformed_body` would blame a \
        provider that did nothing wrong: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [
        // Every one of these is written as the JSON ESCAPE TEXT rather than as
        // the scalar itself, so this source file carries no control character
        // and the body on the wire is plain ASCII any parser accepts. The
        // scalar exists only once the endpoint's JSON has been DECODED, which
        // is exactly where the rule under test lives.
        ("a line feed (Cc)", #"\n"#),
        ("a carriage return (Cc)", #"\r"#),
        ("NUL (Cc)", #"\u0000"#),
        ("a C1 control (Cc)", #"\u0085"#),
        ("a bidi override (Cf)", #"\u202E"#),
        ("a zero-width joiner (Cf)", #"\u200D"#),
        ("a private-use scalar (Co)", #"\uE000"#),
        ("a noncharacter (Cn)", #"\uFDD0"#),
        ("a line separator (Zl)", #"\u2028"#),
        ("a paragraph separator (Zp)", #"\u2029"#),
    ])
    func `fails a backend whose id carries a scalar it will not render`(
        what: String, escaped: String
    ) throws {
        // The escape is JSON'S, so the body on the wire is perfectly well-formed
        // and only the DECODED id is hostile. That is the whole distinction
        // between `malformed_body` and `identifier_not_renderable`, and a
        // fixture that planted a raw byte instead would collapse it.
        #expect(canaryIsAbsent)
        let answer = try answer(listing: ["\(Self.marker)\(escaped)tail"])

        let row = try #require(answer.row("served"), "\(what): \(answer.raw.prefix(600))")
        #expect(row.listing == "unavailable", "\(what): \(row.raw)")
        #expect(row.fault == CatalogueFault.identifierNotRenderable, """
        \(what) in an id came back as `\(row.fault ?? "nothing")`. The body is valid JSON, so \
        `malformed_body` blames the provider for cowork's own rendering rule: \(row.raw)
        """)
        #expect(row.modelIDs.isEmpty, "\(what): \(row.raw)")
        #expect(!answer.raw.contains(Self.marker), """
        \(what) was stripped and the rest of the id was rendered anyway. A repaired id names a \
        model nobody offers, and the caller feeds it straight back into `dispatch`: \
        \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `fails the whole backend rather than the one id it refused`() throws {
        // A listing is a set. Dropping the member cowork objected to and
        // rendering the rest hands the caller a catalogue that is quietly
        // shorter than the one the provider published.
        #expect(canaryIsAbsent)
        let answer = try answer(listing: ["CATALOGUE-INNOCENT-ID", "\(Self.marker)\\u202Etail"])

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.fault == CatalogueFault.identifierNotRenderable, "\(row.raw)")
        #expect(!answer.raw.contains("CATALOGUE-INNOCENT-ID"), """
        the ids beside the refused one were rendered, so the answer is a partial listing wearing \
        a complete one's clothes: \(answer.raw.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The allowance is one character, not a category

    @Test func `accepts a model id with an ordinary space in it`() throws {
        // Measured rather than assumed: a real configured model on this machine
        // has spaces in its name, and a build that refused `Zs` wholesale would
        // report that provider as having nothing to offer.
        #expect(canaryIsAbsent)
        let spaced = "Ornith 1.0 9B 4bit"
        let answer = try answer(listing: [spaced])

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "catalogue", """
        an id containing U+0020 was refused. The allowance is one character, and it is this one: \
        \(row.raw)
        """)
        #expect(byteIdentical(row.modelIDs.first, spaced), """
        `\(row.modelIDs.first ?? "nothing")` is not the id the provider listed: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: [("a no-break space", #"\u00A0"#),
                      ("an ideographic space", #"\u3000"#)])
    func `refuses a space that is not U+0020`(what: String, escaped: String) throws {
        // The allowance is ONE CHARACTER. A build that allowed `Zs` would accept
        // a scalar that renders as blank and is not a space — which is how one
        // id becomes two that look identical in every log a caller reads.
        #expect(canaryIsAbsent)
        let answer = try answer(listing: ["\(Self.marker)\(escaped)tail"])

        let row = try #require(answer.row("served"), "\(what): \(answer.raw.prefix(600))")
        #expect(row.fault == CatalogueFault.identifierNotRenderable, """
        \(what) was accepted as though it were U+0020: \(row.raw)
        """)
        #expect(!answer.raw.contains(Self.marker), "\(what): \(answer.raw.prefix(600))")
        #expect(canaryIsAbsent)
    }

    // MARK: Exactly, or not at all

    @Test(arguments: [
        ("a backslash", #"red\\path"#, "red\\path"),
        ("a quotation mark", #"red\"quoted\"model"#, "red\"quoted\"model"),
        ("a non-ASCII letter", "Ωmega/modèle", "Ωmega/modèle"),
        ("an astral scalar", "red/🜁-model", "red/🜁-model"),
    ])
    func `renders an id as the exact bytes the provider sent`(
        what: String, escaped: String, expected: String
    ) throws {
        // None of these is in a refused category, so every one of them must
        // arrive whole. An id rendered through a display escape is a string the
        // caller cannot dispatch with, and it would be rendered `\\` and `\u{22}`
        // rather than what the provider actually published.
        #expect(canaryIsAbsent)
        let answer = try answer(listing: [escaped])

        let row = try #require(answer.row("served"), "\(what): \(answer.raw.prefix(600))")
        #expect(row.listing == "catalogue", "\(what): \(row.raw)")
        #expect(byteIdentical(row.modelIDs.first, expected), """
        \(what) came back as `\(row.modelIDs.first ?? "nothing")` rather than `\(expected)`. An \
        id is fed straight back into `dispatch`, and an escaped one names nothing: \(row.raw)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `renders a very long id whole rather than cutting it`() throws {
        // The bound every other rendered field here carries is the wrong shape
        // for this one: a truncated id is not a shorter id, it is a different
        // model that does not exist. Two thousand characters is longer than any
        // real name and well inside one 32 KB page.
        #expect(canaryIsAbsent)
        let long = "CATALOGUE-LONG-" + String(repeating: "m", count: 2000)
        let answer = try answer(listing: [long])

        let row = try #require(answer.row("served"), "\(answer.raw.prefix(600))")
        #expect(row.listing == "catalogue", "\(row.raw.prefix(400))")
        #expect(byteIdentical(row.modelIDs.first, long), """
        a \(long.utf8.count)-byte id came back as \(row.modelIDs.first?.utf8.count ?? 0) bytes. \
        A cut id names a model that does not exist, and nothing in the row says it was cut: \
        \(row.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
