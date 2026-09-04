@testable import CoworkKit
import Foundation
import Testing

/// The small TOML reader cowork's configuration is written in.
///
/// It reads what `examples/config.toml` uses and refuses everything else by
/// name. That refusal is the point: a reader that quietly mis-reads a line it
/// does not understand makes a configuration mean something its author never
/// wrote.
@Suite
struct TOMLTests {

    // MARK: Values

    @Test func `reads a string, a boolean and a whole number`() throws {
        let document = try CoworkTOML.read("""
        executable = "/bin/x"
        prepend_exe_dir_to_path = true
        timeout_seconds = 1800
        """)

        #expect(document["executable"]?.string == "/bin/x")
        #expect(document["prepend_exe_dir_to_path"]?.boolean == true)
        #expect(document["timeout_seconds"]?.integer == 1800)
    }

    @Test func `reads an array of strings`() throws {
        let document = try CoworkTOML.read(#"args = ["run", "{task}", "--json"]"#)

        #expect(document["args"]?.strings == ["run", "{task}", "--json"])
    }

    @Test func `reads an array that wraps across lines`() throws {
        // Valid TOML and the natural way to write a long argv — claude's real
        // row is nine arguments, and a reader that broke on the wrap would
        // report a typo at a continuation line.
        let document = try CoworkTOML.read("""
        args = [
          "-p",
          "--output-format", "stream-json",
          "--verbose",
        ]
        """)

        #expect(document["args"]?.strings == ["-p", "--output-format", "stream-json", "--verbose"])
    }

    @Test func `reads an inline table`() throws {
        let document = try CoworkTOML.read(
            #"tool_args = { approval-policy = "never", sandbox = "danger-full-access" }"#)

        #expect(document["tool_args"]?.table?["approval-policy"]?.string == "never")
        #expect(document["tool_args"]?.table?["sandbox"]?.string == "danger-full-access")
    }

    @Test func `an array of anything but strings is not a string array`() throws {
        // Not "close enough" — a different value. Reading it as one would hand
        // a worker an argv the file never authorised.
        let document = try CoworkTOML.read("mixed = [\"a\", 1]")

        #expect(document["mixed"]?.strings == nil)
        #expect(document["mixed"]?.array?.count == 2)
    }

    // MARK: Tables

    @Test func `nests a dotted table header`() throws {
        let document = try CoworkTOML.read("""
        [cli.grok.env]
        GROK_CLAUDE_MCPS_ENABLED = "false"
        """)

        let environment = document["cli"]?.table?["grok"]?.table?["env"]?.table
        #expect(environment?["GROK_CLAUDE_MCPS_ENABLED"]?.string == "false")
    }

    @Test func `keeps sibling tables apart under one parent`() throws {
        let document = try CoworkTOML.read("""
        [cli.a]
        executable = "/bin/a"

        [cli.b]
        executable = "/bin/b"
        """)

        #expect(document["cli"]?.table?["a"]?.table?["executable"]?.string == "/bin/a")
        #expect(document["cli"]?.table?["b"]?.table?["executable"]?.string == "/bin/b")
    }

    // MARK: Comments are not content, and content is not a comment

    @Test func `drops a trailing comment`() throws {
        let document = try CoworkTOML.read("""
        # the whole line is a comment
        credential = "env:ANTHROPIC_API_KEY"   # a POINTER, never the secret itself
        """)

        #expect(document["credential"]?.string == "env:ANTHROPIC_API_KEY")
    }

    @Test(arguments: ["a#b", "#", "ends#", "#starts", "a # b"])
    func `a hash inside a string is a character the author wrote`(value: String) throws {
        let document = try CoworkTOML.read("key = \"\(value)\"")

        #expect(document["key"]?.string == value)
    }

    // MARK: Refusing rather than guessing — ADR 005 clause 3

    // These assert only THAT a document is refused, never which case. Naming
    // the parser's own errors would pin somebody else's wording — the contract
    // cowork owns is that a file it cannot read stops it, and every one of
    // these used to be a bug in a reader written here.

    @Test(arguments: [
        // Two declarations of one table: the file says two things and the
        // reader would pick one, which is a decision nobody made.
        "[cli.x]\nexecutable = \"/bin/one\"\n\n[cli.x]\nexecutable = \"/bin/two\"",
        // The same key twice.
        "executable = \"/bin/one\"\nexecutable = \"/bin/two\"",
        // A table over a scalar — the hand-written reader lost the scalar
        // silently, which is what a review found.
        "cli = \"x\"\n\n[cli.a]\nexecutable = \"/bin/a\"",
        #"key = "unclosed"#,           // a string that never ends
        "[cli.x",                       // a header that never closes
        "just some words",              // neither a key nor a header
        "args = [\n  \"run\",",         // an array left open at end of file
    ])
    func `refuses a document it cannot read rather than guessing`(document: String) {
        #expect(throws: (any Error).self) { try CoworkTOML.read(document) }
    }

    @Test(arguments: ["1979-05-27T07:32:00Z", "3.14", "07:32:00"])
    func `refuses a value shape cowork's format does not use`(value: String) {
        // Real TOML this build does not read. Refused rather than coerced:
        // cowork's configuration uses none of it, and improvising here would
        // make a file mean something its author never wrote.
        #expect(throws: (any Error).self) { try CoworkTOML.read("key = \(value)") }
    }

    @Test func `an escaped quote is a character, not the end of the string`() throws {
        // A bug the hand-written reader had, and the reason this is a library
        // now: every scanner in it counted quotes, so one escape getting past
        // inverted its idea of what was inside a string and what was code.
        let document = try CoworkTOML.read(#"key = "a\"b"   # a comment"#)

        #expect(document["key"]?.string == #"a"b"#)
    }

    @Test func `a comma inside a string is not an element boundary`() throws {
        let document = try CoworkTOML.read(#"args = ["a,b", "c"]"#)

        #expect(document["args"]?.strings == ["a,b", "c"])
    }

    @Test func `a file it cannot open is a fault, not malformed contents`() {
        // The one refusal that is still cowork's own: "I could not open it" and
        // "your configuration is wrong" need different fixes.
        #expect(throws: CoworkTOML.Malformed.unreadable(path: "/tmp/cowork-must-not-exist.toml")) {
            try CoworkTOML.read(contentsOf: "/tmp/cowork-must-not-exist.toml")
        }
    }

    // MARK: The real file

    @Test func `reads the real example configuration without refusing any of it`() throws {
        let document = try CoworkTOML.read(contentsOf: DescriptorTests.exampleConfigPath)

        #expect(document["cli"]?.table?.keys.sorted() == ["claude", "codex", "grok", "opencode", "opencode-multi"])
        #expect(document["provider"]?.table?.keys.sorted() == ["anthropic", "local", "nvidia", "omlx"])
    }
}
