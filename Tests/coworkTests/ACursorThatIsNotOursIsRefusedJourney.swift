//: @use-case:dispatch.enumeration.a_cursor_that_is_not_ours_is_refused_by_name
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_cursor_that_is_not_ours_is_refused_by_name`.
///
/// The cursor is a strictly validated continuation token and deliberately not
/// called integrity-protected, because no secret exists to protect it: version,
/// records-root identity and last identifier, every field checked on its own.
/// Tampering can only change where a caller resumes, which the weak-consistency
/// contract already permits — so the thing that must hold is the ANSWER. A
/// cursor from somewhere else is refused by the name `cursorInvalid`, never
/// answered by quietly starting again at the beginning and never by quietly
/// narrowing the traversal to whatever the damaged token happened to point at.
///
/// Both wrong answers are silent, which is why this needs a journey rather than
/// a unit test: what a caller is TOLD is the whole behaviour, and a caller is
/// told it over the wire.
///
/// Both roots below hold records. A refusal against an empty root could not be
/// told apart from a traversal that simply had nothing to return.
@Suite
struct ACursorThatIsNotOursIsRefusedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A cowork over one named records root, with the same configuration each
    /// time — so the only thing that differs between two servers is the store.
    private func serving(_ root: String) throws -> [String: String] {
        var environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
        environment["COWORK_RECORDS"] = stage.path(root)
        return environment
    }

    private func stocked(_ root: String, from rank: Int) throws -> [String: String] {
        let records = URL(fileURLWithPath: stage.path(root))
        for offset in 0..<4 {
            try plant(PlantedRecord(id: plantedIdentifier(rank + offset),
                                    task: "LIST JOURNEY: planted in \(root)"), under: records)
        }
        return try serving(root)
    }

    /// What `list` said when handed this token, and nothing else about it.
    private func answering(_ token: String, _ environment: [String: String]) throws -> ListedPage {
        try listedPage(from: environment, after: token, maxRows: 2)
    }

    @Test func `a cursor minted against another records root is refused by name`() throws {
        let ours = try stocked("dispatches-ours", from: 10)
        let theirs = try stocked("dispatches-theirs", from: 50)

        let mintedElsewhere = try #require(
            try listedPage(from: theirs, maxRows: 2).cursor,
            "the other root gave out no cursor, so there is nothing to carry across")

        let refused = try answering(mintedElsewhere, ours)

        #expect(refused.isError, "a foreign cursor was answered as though it were ours")
        #expect(refused.raw.contains("cursorInvalid"),
                "refused by a name a caller can branch on: \(refused.raw)")
        #expect(refused.rows.isEmpty,
                """
                    and answered with nothing — a refusal that also returns rows is a silent \
                    restart wearing an error message
                    """)
    }

    @Test func `a truncated cursor is refused rather than resumed`() throws {
        let ours = try stocked("dispatches-ours", from: 10)
        let genuine = try #require(try listedPage(from: ours, maxRows: 2).cursor,
                                   "no cursor was issued, so there is nothing to damage")

        let refused = try answering(String(genuine.dropLast(3)), ours)

        #expect(refused.isError)
        #expect(refused.raw.contains("cursorInvalid"),
                "the refusal did not name the cursor: \(refused.raw)")
        #expect(refused.rows.isEmpty,
                """
                    a token that decoded to less than a whole cursor must not be completed \
                    by guesswork
                    """)
    }

    @Test func `a cursor with a character changed is refused rather than followed`() throws {
        let ours = try stocked("dispatches-ours", from: 10)
        let genuine = try #require(try listedPage(from: ours, maxRows: 2).cursor,
                                   "no cursor was issued, so there is nothing to damage")
        // One character, at the front, where a version and a root identity are
        // the most likely things to live.
        let tampered = "Z" + String(genuine.dropFirst())

        let refused = try answering(tampered, ours)

        #expect(refused.isError)
        #expect(refused.raw.contains("cursorInvalid"),
                "the refusal did not name the cursor: \(refused.raw)")
        #expect(refused.rows.isEmpty)
    }

    @Test(arguments: [
        "not-a-cursor",
        // An identifier is the one wrong value a caller is most likely to have
        // to hand, and the one a lenient reader is most likely to accept.
        "d_00000001-0000-4000-8000-000000000000",
        "eyJ2ZXJzaW9uIjo5OTk5fQ",
        "../../../etc/passwd",
    ])
    func `something that was never a cursor is refused by name`(token: String) throws {
        let ours = try stocked("dispatches-ours", from: 10)

        let refused = try answering(token, ours)

        #expect(refused.isError, "\(token) was read as a cursor")
        #expect(refused.raw.contains("cursorInvalid"),
                "\(token) was refused, but not by a name: \(refused.raw)")
        #expect(refused.rows.isEmpty,
                """
                    \(token) was answered with rows, which is a restart or a narrowing and \
                    the caller cannot tell which
                    """)
    }
}
//: @use-case:end dispatch.enumeration.a_cursor_that_is_not_ours_is_refused_by_name
