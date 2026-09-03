//: @use-case:dispatch.next_call.a_listing_never_carries_a_directive
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_listing_never_carries_a_directive`.
///
/// **The justification changed and the row survived it.** v1 excluded `list` and
/// `output` because a cursor is "the next call expressed as data". Round one,
/// finding 9 called that a category error and it is right: a cursor is
/// continuation DATA, not an invocation — it carries no tool name and not
/// necessarily the arguments needed to reproduce the query. That claim is
/// withdrawn, and pagination is out of this slice entirely.
///
/// What is left is narrower, mechanical, and worth a row on its own:
/// **`Listing.swift` renders a `state:` line per row.** An implementation that
/// hung the directive off the place a state is printed — the obvious place —
/// leaks one into every row of every page, each naming a different dispatch,
/// none of them the one a caller asked about. This suite is the arm that sees
/// that, and it stages three live dispatches so the leak has three chances to
/// show rather than one.
///
/// It says nothing about whether `list` should ever gain a directive of its own.
/// That is a question this slice does not answer and does not prejudge.
@Suite
struct AListingNeverCarriesADirectiveJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `every row of a listing states a state and no line states a directive`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": nextCallPayload("one"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start", ["intent": "a journey dispatch", "task": nextCallPayload("two"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": nextCallPayload("three"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 5, "dispatch_list", ["scope": "global"]) },
            { replies in .call(id: 6, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let page = try #require(replies[5]).text
        let carrier = try #require(replies[6]).text

        #expect(directs(carrier), """
        THE CONTROL. One of these three records really is being directed about by \
        a tool that carries it — so an empty page below is a decision rather than \
        a build that states nothing anywhere. \(carrier)
        """)

        let lines = page.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.filter { $0.hasPrefix("id: ") }.count == 3,
                "the staging holds: three records to leak into. \(page)")
        #expect(lines.filter { $0.hasPrefix("state: ") }.count == 3, """
        and every one of them renders a state — which is precisely the line a \
        naive build would hang a directive off. \(page)
        """)
        #expect(directiveLookalikes(in: page).isEmpty, """
        A leak here is not one wrong line, it is one per row, each naming a \
        different dispatch and none of them the one the caller asked about. \(page)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an output page carries no directive of its own`() throws {
        #expect(canaryIsAbsent)
        // Read from line ONE rather than by scanning, and that is the fix for a
        // real flaw in RED's first pass: an output page embeds the worker's own
        // bytes, so scanning the whole reply for a directive-shaped line asserts
        // a property of the WORKER while claiming one of cowork. Line one is
        // cowork's or it is nobody's.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("something to page over"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_output",
                               ["id": minted(replies, at: 2), "source": "stdout"]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let page = try #require(replies[3])
        let carrier = try #require(replies[4]).text

        #expect(directs(carrier), "THE CONTROL — see the listing arm. \(carrier)")
        #expect(!page.isError, "\(page.text)")
        #expect(!directs(page.text), """
        `output` is a reader of bytes and this slice gives it nothing to say \
        about what to call. \(page.text)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_listing_never_carries_a_directive
