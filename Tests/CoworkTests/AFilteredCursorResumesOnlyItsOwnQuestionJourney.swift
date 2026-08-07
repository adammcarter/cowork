//: @use-case:dispatch.enumeration.a_filtered_cursor_resumes_only_its_own_question
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_filtered_cursor_resumes_only_its_own_question`.
///
/// A cursor resumed under a different filter is a traversal whose meaning
/// changed mid-flight: matches before the position are silently skipped and
/// nothing says so. So the cursor carries a canonical filter fingerprint and a
/// mismatch is `cursorInvalid` — refused BY NAME, before any scan. Only the
/// task predicate is folded before fingerprinting; every exact field
/// fingerprints its exact bytes, so `backend: Claude` and `backend: claude`
/// are different questions while two caseless-equivalent task needles are the
/// same one. The fingerprint must also be a VALUE — stable across processes —
/// and must not carry the caller's question in readable form.
@Suite
struct AFilteredCursorResumesOnlyItsOwnQuestionJourney {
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

    /// Enough matching records that any filtered page of one row must
    /// continue.
    private func plantMatchingRecords(_ count: Int, task: String = "FILTER JOURNEY: auth work",
                                      backend: String = "list_journey_planted") throws {
        for rank in 1...count {
            try plant(PlantedRecord(id: plantedIdentifier(rank), backend: backend, task: task),
                      under: records)
        }
    }

    @Test func `resumes an identical filter across processes`() throws {
        try plantMatchingRecords(4)
        let environment = try stagedEnvironment()

        let first = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                           maxRows: 1)
        #expect(first.identifiers == [plantedIdentifier(1)], "\(first.raw)")
        let cursor = try #require(first.cursor,
                                  "four matches, one row asked for, no continuation: \(first.raw)")

        // A NEW process: the fingerprint has to be a value, not a memory. A
        // process-randomised hash here would refuse its own sibling's cursor.
        let second = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                            after: cursor, maxRows: 1)
        #expect(!second.isError,
                """
                    the same question resumed in a fresh process was refused — the \
                    fingerprint is not stable across processes: \(second.raw)
                    """)
        #expect(second.identifiers == [plantedIdentifier(2)],
                "the traversal picked up exactly where it left off: \(second.raw)")

        let walked = try everyFilteredListedPage(from: environment, filter: ["task": "auth"],
                                                 maxRows: 1)
        #expect(walked.flatMap(\.identifiers) == (1...4).map(plantedIdentifier),
                "and the whole walk terminates with every match once: \(walked.count) pages")
    }

    @Test func `refuses a cursor under a changed question by name`() throws {
        try plantMatchingRecords(4)
        let environment = try stagedEnvironment()
        let minted = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                            maxRows: 1)
        let cursor = try #require(minted.cursor, "no continuation to abuse: \(minted.raw)")

        let changedQuestions: [(name: String, filter: [String: Any])] = [
            ("a changed task needle", ["task": "parser"]),
            ("an added backend predicate", ["task": "auth", "backend": "list_journey_planted"]),
            ("the task predicate removed", [:]),
            ("a different field entirely", ["state": "succeeded"]),
        ]
        for changed in changedQuestions {
            let page = try filteredListedPage(from: environment, filter: changed.filter,
                                              after: cursor)
            #expect(page.isError,
                    """
                        \(changed.name) resumed a cursor minted under task: auth — matches \
                        behind the position are now silently unreachable and nothing said \
                        so: \(page.raw)
                        """)
            #expect(page.raw.contains("cursorInvalid"),
                    "\(changed.name): refused by the name the tool already refuses with: \(page.raw)")
            #expect(page.rows.isEmpty, "\(changed.name): a refusal returns no rows")
        }
    }

    @Test func `refuses a workspace null and absent switch`() throws {
        for rank in 1...3 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "FILTER JOURNEY: nowhere at all"),
                      under: records)
        }
        let environment = try stagedEnvironment()

        let minted = try filteredListedPage(from: environment,
                                            filter: ["workspace": NSNull()], maxRows: 1)
        let cursor = try #require(minted.cursor, "no continuation minted: \(minted.raw)")

        // null → absent: the restriction silently widens.
        let widened = try filteredListedPage(from: environment, filter: [:], after: cursor)
        #expect(widened.isError && widened.raw.contains("cursorInvalid"),
                "workspace: null and no workspace key are different questions: \(widened.raw)")

        // null → a path: the restriction silently moves.
        let moved = try filteredListedPage(from: environment,
                                           filter: ["workspace": "/tmp/somewhere"],
                                           after: cursor)
        #expect(moved.isError && moved.raw.contains("cursorInvalid"),
                "null is not a path: \(moved.raw)")
    }

    @Test func `refuses an exact case change and resumes a caseless task equivalent`() throws {
        try plantMatchingRecords(3, task: "FILTER JOURNEY: die Straße besuchen",
                                 backend: "Claude")
        let environment = try stagedEnvironment()

        // Exact field: one bit of case is a different fingerprint.
        let byBackend = try filteredListedPage(from: environment,
                                               filter: ["backend": "Claude"], maxRows: 1)
        let backendCursor = try #require(byBackend.cursor, "\(byBackend.raw)")
        let caseChanged = try filteredListedPage(from: environment,
                                                 filter: ["backend": "claude"],
                                                 after: backendCursor)
        #expect(caseChanged.isError && caseChanged.raw.contains("cursorInvalid"),
                """
                    backend is EXACT, so its fingerprint is its exact bytes — folding it \
                    would let this resume skip every earlier `claude` match silently: \
                    \(caseChanged.raw)
                    """)

        // Task: the one folded field. Two caseless-equivalent needles are ONE
        // semantic filter and share a fingerprint.
        let byTask = try filteredListedPage(from: environment, filter: ["task": "STRASSE"],
                                            maxRows: 1)
        let taskCursor = try #require(byTask.cursor, "\(byTask.raw)")
        let equivalent = try filteredListedPage(from: environment, filter: ["task": "straße"],
                                                after: taskCursor, maxRows: 1)
        #expect(!equivalent.isError,
                """
                    STRASSE and straße fold to one canonical needle — the same question \
                    in different clothes resumes: \(equivalent.raw)
                    """)
        #expect(equivalent.identifiers == [plantedIdentifier(2)],
                "and it resumes at the right place: \(equivalent.raw)")
    }

    @Test func `refuses an unfiltered cursor for a filtered walk and back`() throws {
        try plantMatchingRecords(3)
        let environment = try stagedEnvironment()

        let unfiltered = try listedPage(from: environment, maxRows: 1)
        let plainCursor = try #require(unfiltered.cursor, "\(unfiltered.raw)")
        let narrowedResume = try filteredListedPage(from: environment,
                                                    filter: ["task": "auth"],
                                                    after: plainCursor)
        #expect(narrowedResume.isError && narrowedResume.raw.contains("cursorInvalid"),
                """
                    an unfiltered continuation resumed under a filter is a narrowing \
                    nothing announced: \(narrowedResume.raw)
                    """)

        let filtered = try filteredListedPage(from: environment, filter: ["task": "auth"],
                                              maxRows: 1)
        let filteredCursor = try #require(filtered.cursor, "\(filtered.raw)")
        let widenedResume = try listedPage(from: environment, after: filteredCursor)
        #expect(widenedResume.isError && widenedResume.raw.contains("cursorInvalid"),
                """
                    a filtered continuation resumed without its filter is a widening \
                    nothing announced: \(widenedResume.raw)
                    """)
    }

    @Test func `keeps the question out of the token`() throws {
        try plantMatchingRecords(3, task: "FILTER JOURNEY: SEEKRIT-payload-auth",
                                 backend: "seekrit_backend_name")
        let environment = try stagedEnvironment()

        let page = try filteredListedPage(
            from: environment,
            filter: ["task": "SEEKRIT-payload", "backend": "seekrit_backend_name",
                     "workspace": NSNull()],
            maxRows: 1)
        let cursor = try #require(page.cursor, "no continuation minted: \(page.raw)")

        // The token is unpadded base64url; decode it and look for the
        // caller's own words in the octets. The cursor needs only the
        // protected fingerprint, and a fingerprint that can be read back is a
        // disclosure channel through every log a token lands in.
        var base64 = cursor.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        let decoded = try #require(Data(base64Encoded: base64),
                                   "the cursor stopped being base64url: \(cursor)")
        for secret in ["SEEKRIT-payload", "seekrit_backend_name"] {
            let needle = Array(secret.utf8)
            let octets = Array(decoded)
            let leaked = octets.count >= needle.count
                && (0...(octets.count - needle.count)).contains { start in
                    Array(octets[start..<(start + needle.count)]) == needle
                }
            #expect(!leaked,
                    "the caller's `\(secret)` travels readable inside the cursor token")
        }
    }
}
//: @use-case:end dispatch.enumeration.a_filtered_cursor_resumes_only_its_own_question
