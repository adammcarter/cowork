@testable import CoworkKit
import Foundation
import Testing

/// Whether a worker dies with the session that started it, or outlives it.
///
/// Three layers decide it and the most specific one wins:
///
/// ```
///   [general] workers.attachment     the machine's standing answer
///   [cli.<row>] workers.attachment   one row's answer, for every dispatch to it
///   dispatch_start workers   one dispatch's answer
/// ```
///
/// Each layer is optional, and absent everywhere is `attached` — the behaviour
/// every configuration written before this existed already had. A default that
/// went the other way would detach every worker on every machine that upgraded,
/// which is the one outcome nobody asked for.
@Suite
struct AWorkerMayBeDetachedFromTheSessionThatStartedItTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    private let row = """
        [cli.x]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        """

    // MARK: The machine's standing answer

    @Test func `a file with no general table leaves every worker attached`() throws {
        let read = try read(row)
        #expect(read.general.workers == .attached)
    }

    @Test func `a general table with no workers key leaves every worker attached`() throws {
        let read = try read(row + "\n\n[general]\n")
        #expect(read.general.workers == .attached)
    }

    @Test func `a machine may say its workers outlive the session`() throws {
        let read = try read(row + "\n\n[general]\nworkers.attachment = \"detached\"\n")
        #expect(read.general.workers == .detached)
    }

    @Test func `a machine may say so in the word it already had`() throws {
        let read = try read(row + "\n\n[general]\nworkers.attachment = \"attached\"\n")
        #expect(read.general.workers == .attached)
    }

    // MARK: Refused by name

    @Test func `a word that is neither is refused naming both`() throws {
        #expect {
            try read(row + "\n\n[general]\nworkers.attachment = \"orphaned\"\n")
        } throws: { error in
            guard case let .unknownWorkerAttachment(table, named) =
                error as? Configuration.Invalid else { return false }
            return table == "general" && named == "orphaned"
        }
    }

    @Test func `a workers value of the wrong type is refused by name`() throws {
        #expect {
            try read(row + "\n\n[general]\nworkers.attachment = 3\n")
        } throws: { error in
            guard case let .wrongType(table, key, _) =
                error as? Configuration.Invalid else { return false }
            return table == "general.workers" && key == "attachment"
        }
    }

    @Test func `a key the general table does not hold is refused by name`() throws {
        #expect {
            try read(row + "\n\n[general]\nworkerss = \"detached\"\n")
        } throws: { error in
            guard case let .unknownKey(table, key) =
                error as? Configuration.Invalid else { return false }
            return table == "general" && key == "workerss"
        }
    }

    @Test func `a general table that is not a table is refused by name`() throws {
        #expect {
            // BEFORE the row, because a bare key written after `[cli.x]` is a
            // key OF that table and would be refused as one — a true refusal
            // about a different mistake.
            try read("general = \"detached\"\n\n" + row)
        } throws: { error in
            guard case let .wrongType(table, key, _) =
                error as? Configuration.Invalid else { return false }
            return table == "" && key == "general"
        }
    }

    // MARK: One row's answer

    @Test func `a row with no workers key defers to the machine`() throws {
        let read = try read(row + "\n\n[general]\nworkers.attachment = \"detached\"\n")
        #expect(read.backends["x"]?.workers == nil)
        #expect(read.attachment(of: "x") == .detached)
    }

    @Test func `a row may detach every dispatch to it`() throws {
        let read = try read(row + "\nworkers.attachment = \"detached\"\n")
        #expect(read.general.workers == .attached)
        #expect(read.backends["x"]?.workers == .detached)
        #expect(read.attachment(of: "x") == .detached)
    }

    @Test func `a row may keep its workers attached on a detached machine`() throws {
        let read = try read(row + "\nworkers.attachment = \"attached\"\n"
            + "\n[general]\nworkers.attachment = \"detached\"\n")
        #expect(read.attachment(of: "x") == .attached)
    }

    @Test func `a row whose word is neither is refused naming the row`() throws {
        #expect {
            try read(row + "\nworkers.attachment = \"loose\"\n")
        } throws: { error in
            guard case let .unknownWorkerAttachment(table, named) =
                error as? Configuration.Invalid else { return false }
            return table == "cli.x" && named == "loose"
        }
    }

    @Test func `a row whose workers value is the wrong type is refused by name`() throws {
        #expect {
            try read(row + "\nworkers.attachment = true\n")
        } throws: { error in
            guard case let .wrongType(table, key, _) =
                error as? Configuration.Invalid else { return false }
            return table == "cli.x.workers" && key == "attachment"
        }
    }

    // MARK: One dispatch's answer

    @Test func `a dispatch may override the row and the machine`() throws {
        let read = try read(row + "\nworkers.attachment = \"attached\"\n"
            + "\n[general]\nworkers.attachment = \"attached\"\n")
        #expect(read.attachment(of: "x", asked: .detached) == .detached)
    }

    @Test func `a dispatch that asks for nothing takes the row's answer`() throws {
        let read = try read(row + "\nworkers.attachment = \"detached\"\n")
        #expect(read.attachment(of: "x", asked: nil) == .detached)
    }

    @Test func `a dispatch may attach a worker on a detached row`() throws {
        let read = try read(row + "\nworkers.attachment = \"detached\"\n")
        #expect(read.attachment(of: "x", asked: .attached) == .attached)
    }

    @Test func `a dispatch to a row this file never named still has an answer`() throws {
        let read = try read(row + "\n\n[general]\nworkers.attachment = \"detached\"\n")
        #expect(read.attachment(of: "nobody") == .detached)
    }

    // MARK: The word on the wire

    @Test(arguments: WorkerAttachment.allCases)
    func `every attachment round-trips through the word a record stores`(
        attachment: WorkerAttachment
    ) {
        #expect(WorkerAttachment(rawValue: attachment.rawValue) == attachment)
    }

    @Test func `the two words are the only two`() {
        #expect(Set(WorkerAttachment.allCases.map(\.rawValue)) == ["attached", "detached"])
    }

    @Test func `the older bare spelling is refused by name rather than read as nothing`() throws {
        #expect(throws: Configuration.Invalid.self) {
            try read(row + "\n\n[general]\nworkers = \"detached\"\n")
        }
        #expect {
            try read(row + "\n\n[general]\nworkers = \"detached\"\n")
        } throws: { error in
            guard case let .wrongType(table, key, wanted) = error as? Configuration.Invalid else { return false }
            return table == "general" && key == "workers" && wanted.contains("workers.attachment")
        }
    }

    @Test func `a property the workers group does not have is refused by name`() throws {
        #expect {
            try read(row + "\n\n[general]\nworkers.attachmnt = \"detached\"\n")
        } throws: { error in
            guard case let .unknownKey(table, key) = error as? Configuration.Invalid else { return false }
            return table == "general.workers" && key == "attachmnt"
        }
    }
}
