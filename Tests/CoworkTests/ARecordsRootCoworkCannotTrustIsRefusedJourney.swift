//: @use-case:dispatch.enumeration.a_records_root_cowork_cannot_trust_is_refused_at_startup
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_records_root_cowork_cannot_trust_is_refused_at_startup`.
///
/// `list` enumerates every task, path and outcome under a records root. That is
/// intended — one records root is one trust domain — but round 5 was right that
/// writing the sentence down does not make it true. Most of it already is: the
/// store creates the root `0700` and RE-APPLIES `0700` to a root that already
/// existed, so a group- or world-readable root does not survive opening. Two
/// gaps close here: a root owned by another account, and a root reached through
/// a symlink.
///
/// It has to be a journey because the refusal happens BEFORE anything is served,
/// and "before" is the claim. A check tested in isolation shows that a function
/// threw; only the built executable shows that no tool was ever offered on top
/// of a store cowork may not trust.
///
/// What the refusal SAYS travels on standard error, which the shared client
/// discards — so this pins the refusal and its EXIT STATUS, not its wording.
/// The status has to be its own: `EX_CANTCREAT` already means "the store could
/// not be made", and an operator acts differently on "cowork cannot write here"
/// and "this root is not yours". `EX_NOPERM` is that second answer.
@Suite
struct ARecordsRootCoworkCannotTrustIsRefusedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// What a startup against this records root came to.
    private func starting(over records: String) throws -> Outcome {
        var environment = try stage.configured(
            stage.backend("list_journey_talker",
                          running: try stage.script("talker", "printf 'LIST JOURNEY: spoke\\n'")))
        environment["COWORK_RECORDS"] = records
        return try run([.initialize], environment: environment)
    }

    /// A root this account made and owns. Without it the suite could pass while
    /// cowork refused every records root there has ever been.
    @Test func `a records root this account owns outright is served`() throws {
        let served = try starting(over: stage.path("dispatches"))

        #expect(served.replies[1] != nil,
                "a handshake answered means the store opened and service began")
    }

    @Test func `a records root reached through a symlink is refused before any tool is served`()
        throws
    {
        let real = URL(fileURLWithPath: stage.path("the-real-store"))
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = stage.path("a-link-to-the-store")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real.path)

        let refused = try starting(over: link)

        #expect(refused.replies.isEmpty,
                "not one tool was served over a root whose identity a substitution can change")
        #expect(refused.exitStatus == 77, """
            and it left with the status that means this root is not one cowork may trust, \
            which is not the same answer as a store it could not create
            """)
    }

    @Test func `a records root owned by another account is refused before any tool is served`()
        throws
    {
        // A directory owned by root on the sealed system volume. Nothing here
        // can create, modify or remove anything under it, which is what makes
        // it safe to point a test at.
        let foreign = "/usr/share/man"
        let attributes = try FileManager.default.attributesOfItem(atPath: foreign)
        let owner = try #require(attributes[.ownerAccountID] as? NSNumber,
                                 "\(foreign) has no readable owner, so there is no fixture here")
        #expect(owner.uint32Value != getuid(), """
            \(foreign) belongs to this account — the suite is running as somebody who owns it, \
            and the case under test has not been set up
            """)

        let refused = try starting(over: foreign)

        #expect(refused.replies.isEmpty,
                "not one tool was served over another account's directory")
        #expect(refused.exitStatus == 77, """
            and the reason is the ownership rather than the permissions it happened to fail to \
            change: a root cowork may not trust is its own answer
            """)
    }
}
//: @use-case:end dispatch.enumeration.a_records_root_cowork_cannot_trust_is_refused_at_startup
