//: @use-case:dispatch.durability.the_store_is_private_and_honest_about_failure
import Foundation
import Testing

/// The journey for
/// `dispatch.durability.the_store_is_private_and_honest_about_failure`.
///
/// The row claims two things a real filesystem is the only witness to: that a
/// dispatch's task is readable by its owner and nobody else, and that a store
/// which cannot do its job says so rather than acknowledging work it never
/// recorded. Permissions are enforced by the kernel, not by the code that asks
/// for them, so only a run against a real directory shows what is actually being
/// enforced.
///
/// One outcome is NOT proven here. A filesystem that cannot make the drive
/// promise a write reports that rather than quietly dropping to the weaker
/// flush — but no filesystem on this machine behaves that way on demand, and the
/// only way to reach it is the store's own flush seam, which has no route
/// through the transport. It stays pinned below, in
/// `FileSystemDispatchRecordsTests`.
@Suite
struct PrivateStoreAndHonestFailureJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a dispatch's task is readable by its owner and by nobody else`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "nobody else's business", "backend": "talker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])

        #expect(permissions(of: records.path) == 0o700,
                "the store itself is the user's, however it came to exist")
        #expect(permissions(of: records.appendingPathComponent(id).path) == 0o700)
        #expect(permissions(of: recordFile(of: id, under: records).path) == 0o600,
                "and the file holding the task is owner read-write, never group or world")
        #expect(storedRecord(id, under: records)?["task"] as? String == "nobody else's business",
                "the task really is in there, so the permissions above are protecting something")
    }

    @Test func `a store cowork cannot write refuses to serve rather than accepting work`() throws {
        let configuration = URL(fileURLWithPath: stage.path("config.toml"))
        try stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'"))
            .write(to: configuration, atomically: true, encoding: .utf8)
        // A store whose path runs through a regular file. Nothing can create a
        // directory under it, and nothing about that is destructive — the file
        // is this journey's own.
        let blocking = URL(fileURLWithPath: stage.path("not-a-directory"))
        try Data("a journey put this here".utf8).write(to: blocking)

        let refused = try run([.initialize],
                              environment: ["COWORK_CONFIG": configuration.path,
                                            "COWORK_RECORDS": blocking
                                                .appendingPathComponent("dispatches").path])

        #expect(refused.replies.isEmpty,
                "not one tool was served on top of a store cowork could not make")
        #expect(refused.exitStatus == 73,
                "it left saying it could not create what it needed, rather than accepting a dispatch it could never record")
    }

    @Test func `a record too damaged to read is a fault, never an absent dispatch`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"),
                "it was readable first, so the damage below takes something away")

        try Data("this record was deliberately ruined by a journey".utf8)
            .write(to: recordFile(of: id, under: records))

        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let answer = try #require(read[2])
        #expect(answer.isError)
        #expect(answer.text.contains("fault"),
                "cowork cannot tell you what happened is not the same as this never happened")
        #expect(!answer.text.contains("no such dispatch"),
                "and it must never be dressed up as the identifier having meant nothing")
    }
}
//: @use-case:end dispatch.durability.the_store_is_private_and_honest_about_failure
