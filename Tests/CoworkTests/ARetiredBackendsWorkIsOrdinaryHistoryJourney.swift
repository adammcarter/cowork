//: @use-case:dispatch.enumeration.a_retired_backends_work_is_ordinary_history
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_retired_backends_work_is_ordinary_history`.
///
/// `list` covers the WHOLE ROOT, including records written by a cowork running
/// a different configuration. A backend absent from today's snapshot is
/// ordinary history: filtering by it must find the record, as a confirmed
/// ordinary match, because refusing the name — or validating it against the
/// current capability set — would make retired backends' work permanently
/// unfindable. Enumerable is not the same as closed.
///
/// This is the one filtering journey that spawns a real worker, because the
/// record has to be one a real dispatch wrote under a configuration that then
/// changed — so the canary is asserted before and after.
@Suite
struct ARetiredBackendsWorkIsOrdinaryHistoryJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `finds a dispatch whose backend todays config no longer names`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        // Yesterday's configuration: the backend that is about to retire.
        let yesterday = try stage.configured(
            stage.backend("filter_journey_retired",
                          running: try stage.script("retired",
                                                    "printf 'FILTER JOURNEY: spoke\\n'")))
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "FILTER JOURNEY: work the old courier carried",
                          "backend": "filter_journey_retired", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: yesterday)
        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"),
                "the retired backend really did record an ending first")

        // Today's configuration, over the SAME records root, does not name
        // that backend at all.
        let today = try stage.configured(
            stage.backend("filter_journey_current",
                          running: try stage.script("current",
                                                    "printf 'FILTER JOURNEY: current\\n'")))

        let page = try filteredListedPage(from: today,
                                          filter: ["backend": "filter_journey_retired"])

        #expect(!page.isError,
                """
                    a backend absent from today's config is ordinary history and never a \
                    refusal — the current capability set is not the filter vocabulary: \
                    \(page.raw)
                    """)
        let found = try #require(page.row(id),
                                 "the retired backend's work became unfindable: \(page.raw)")
        #expect(found.display("backend") == "filter_journey_retired",
                "the record's own backend, exactly as it was written")
        #expect(found["filter-membership"] == nil,
                "an established match is confirmed, not unknown: \(page.raw)")

        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.enumeration.a_retired_backends_work_is_ordinary_history
