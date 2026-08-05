//: @use-case:dispatch.enumeration.task_matching_is_canonical_caseless_over_the_raw_task
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.task_matching_is_canonical_caseless_over_the_raw_task`.
///
/// The task filter is Unicode canonical caseless CONTAINS under a pinned,
/// locale-independent profile — full case folding inside canonical
/// normalisation, never ASCII lowercasing (wrong for every non-ASCII task) and
/// never the machine's locale (the same filter would mean different things on
/// two hosts). And it matches the RAW task, never the escaped rendering: you
/// search the words you wrote, not an artefact of how the row is drawn.
///
/// The fixtures are the ones round 3 obligation 25 names: sharp S, sigma
/// forms, composed against decomposed, Cherokee case, and the Turkic dotted I
/// under the deliberately NON-Turkic default profile.
@Suite
struct TaskMatchingIsCanonicalCaselessJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("filter_journey_talker",
                          running: try stage.script("talker", "printf 'FILTER JOURNEY: spoke\\n'")))
    }

    @Test func `matches full unicode case folds not ascii lowercase`() throws {
        let sharpS = plantedIdentifier(1)
        try plant(PlantedRecord(id: sharpS, task: "FILTER JOURNEY: die Straße besuchen"),
                  under: records)
        let sigma = plantedIdentifier(2)
        try plant(PlantedRecord(id: sigma, task: "FILTER JOURNEY: ΟΔΟΣ ΠΑΝΕΠΙΣΤΗΜΙΟΥ"),
                  under: records)
        // Cherokee gained lowercase letters in Unicode 8, and the uppercase
        // letters FOLD TO the lowercase ones — a fixture ASCII lowercasing
        // cannot touch and simple folding gets wrong.
        let cherokee = plantedIdentifier(3)
        try plant(PlantedRecord(id: cherokee, task: "FILTER JOURNEY: ᏣᎳᎩ syllabary"),
                  under: records)
        let environment = try stagedEnvironment()

        let strasse = try filteredListedPage(from: environment, filter: ["task": "STRASSE"])
        #expect(strasse.identifiers == [sharpS],
                "ß folds to ss, so STRASSE finds Straße: \(strasse.raw)")

        // The needle carries a FINAL sigma; the record carries capital sigmas.
        // Both fold to σ, or the fold is not the full one.
        //
        // The needle is UNACCENTED on purpose. It carried a tonos until the
        // implementation ran: canonical caseless folding is about CASE, and an
        // accent is content — U+03CC decomposes to omicron plus a combining
        // acute the record never had, so the match failed for a reason this
        // test was not about. Stripping accents to rescue it would have made
        // `istanbul` find `İstanbul`, which the Turkic test below forbids.
        let odos = try filteredListedPage(from: environment, filter: ["task": "οδος"])
        #expect(odos.identifiers == [sigma],
                "ς, σ and Σ share one folding, so οδός finds ΟΔΟΣ: \(odos.raw)")

        let syllabary = try filteredListedPage(from: environment, filter: ["task": "ꮳꮃꭹ"])
        #expect(syllabary.identifiers == [cherokee],
                "Cherokee case pairs fold together under the full profile: \(syllabary.raw)")
    }

    @Test func `matches composed and decomposed spellings alike`() throws {
        // The record is precomposed U+00C5; the needle is A + U+030A,
        // lowercased. Canonical caseless matching normalises around the fold,
        // so the two spellings are one question.
        let aarhus = plantedIdentifier(1)
        try plant(PlantedRecord(id: aarhus, task: "FILTER JOURNEY: deploy to \u{C5}rhus"),
                  under: records)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["task": "a\u{30A}rhus"])

        #expect(page.identifiers == [aarhus],
                """
                    a decomposed lowercase needle finds the precomposed record — \
                    NFD sits around the fold, or two spellings of one word are two \
                    different questions: \(page.raw)
                    """)
    }

    @Test func `folds turkic i by the locale independent profile`() throws {
        let ascii = plantedIdentifier(1)
        try plant(PlantedRecord(id: ascii, task: "FILTER JOURNEY: FIX THE BUILD IN ISTANBUL"),
                  under: records)
        let dotted = plantedIdentifier(2)
        try plant(PlantedRecord(id: dotted, task: "FILTER JOURNEY: fix the build in \u{130}stanbul"),
                  under: records)
        let environment = try stagedEnvironment()

        // Default (non-Turkic) folding: I folds to i, so the ASCII record
        // matches a plain-i needle. U+0130 folds to i + combining dot, so the
        // dotted record does NOT contain plain `istanbul` contiguously.
        let plain = try filteredListedPage(from: environment, filter: ["task": "istanbul"])
        #expect(plain.identifiers == [ascii],
                """
                    the default profile folds I to i and İ to i-plus-combining-dot: \
                    plain `istanbul` finds ISTANBUL and not İstanbul: \(plain.raw)
                    """)

        // A dotless-ı needle matches neither: ı folds to itself.
        let dotless = try filteredListedPage(from: environment, filter: ["task": "\u{131}stanbul"])
        #expect(dotless.rows.isEmpty,
                """
                    ı is its own letter under the locale-independent profile — a Turkic \
                    tailoring here would make two hosts answer differently: \(dotless.raw)
                    """)

        // Asking with the record's own spelling still finds it.
        let dottedNeedle = try filteredListedPage(from: environment,
                                                  filter: ["task": "\u{130}stanbul"])
        #expect(dottedNeedle.identifiers == [dotted],
                "the record's own spelling is always a match: \(dottedNeedle.raw)")
    }

    @Test func `matches the raw task and never the rendering`() throws {
        // The raw task opens with a real ESC, which the row renders as the
        // six visible characters \u{1B}. The filter searches the words the
        // caller wrote, not the drawing.
        let escaped = plantedIdentifier(1)
        try plant(PlantedRecord(id: escaped, task: "\u{1B}[2J FILTER JOURNEY: auth sweep"),
                  under: records)
        let backslashed = plantedIdentifier(2)
        try plant(PlantedRecord(id: backslashed, task: #"FILTER JOURNEY: fix C:\auth\jwt"#),
                  under: records)
        let environment = try stagedEnvironment()

        let auth = try filteredListedPage(from: environment, filter: ["task": "auth sweep"])
        #expect(auth.identifiers == [escaped],
                "a task opening with ESC is still found by its words: \(auth.raw)")

        // The literal six characters of the escape token match NOTHING: they
        // exist only in the rendering, and searching the rendering would make
        // the filter an artefact of how the row is drawn.
        let lookalike = try filteredListedPage(from: environment, filter: ["task": #"\u{1B}"#])
        #expect(lookalike.rows.isEmpty,
                "the escape token is a rendering, not the record's text: \(lookalike.raw)")

        // One raw backslash finds the path; the doubled rendering does not.
        let single = try filteredListedPage(from: environment, filter: ["task": #"C:\auth"#])
        #expect(single.identifiers == [backslashed],
                "the raw single backslash is what the record holds: \(single.raw)")
        let doubled = try filteredListedPage(from: environment, filter: ["task": #"C:\\auth"#])
        #expect(doubled.rows.isEmpty,
                "the doubled backslash exists only in the display grammar: \(doubled.raw)")
    }

    @Test func `returns a match that lies beyond the preview`() throws {
        // The matching words start after the 2048-byte preview bound, so the
        // returned row cannot SHOW the match — and must be returned anyway,
        // with the exact text behind `status`.
        let long = plantedIdentifier(1)
        let task = "FILTER JOURNEY: " + String(repeating: "x", count: 3000)
            + " the needle beyond the preview"
        try plant(PlantedRecord(id: long, task: task), under: records)

        let page = try filteredListedPage(from: try stagedEnvironment(),
                                          filter: ["task": "needle beyond the preview"])

        let found = try #require(page.row(long),
                                 """
                                     a match past the preview bound was dropped — the filter \
                                     runs on the raw task, not on the preview: \(page.raw)
                                     """)
        #expect(found["task-truncated"] == "true", "the preview is not the whole task")
        #expect(found.display("task")?.contains("needle beyond") != true,
                """
                    the proof of the match is legitimately invisible in the row; `status` \
                    holds the exact text — this is the contract, not a defect: \(page.raw)
                    """)
        #expect(found["filter-membership"] == nil,
                "the match was established from the raw task, so the row is confirmed")
    }

    @Test func `answers identically under different process locales`() throws {
        let sharpS = plantedIdentifier(1)
        try plant(PlantedRecord(id: sharpS, task: "FILTER JOURNEY: die Straße besuchen"),
                  under: records)
        let ascii = plantedIdentifier(2)
        try plant(PlantedRecord(id: ascii, task: "FILTER JOURNEY: FIX ISTANBUL"),
                  under: records)
        let base = try stagedEnvironment()

        var results: [String: [String]] = [:]
        for locale in ["en_US.UTF-8", "tr_TR.UTF-8", "C"] {
            var environment = base
            environment["LANG"] = locale
            environment["LC_ALL"] = locale
            let strasse = try filteredListedPage(from: environment,
                                                 filter: ["task": "STRASSE"])
            let istanbul = try filteredListedPage(from: environment,
                                                  filter: ["task": "istanbul"])
            results[locale] = strasse.identifiers + ["|"] + istanbul.identifiers
        }

        #expect(Set(results.values.map { $0.joined(separator: ",") }).count == 1,
                """
                    the same records and the same filters answered differently under \
                    different process locales — the profile is not locale-independent: \
                    \(results)
                    """)
        #expect(results["tr_TR.UTF-8"] == [sharpS, "|", ascii],
                """
                    and the shared answer is the default-profile one, even under the \
                    Turkic locale that folds I differently: \(results)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.task_matching_is_canonical_caseless_over_the_raw_task
