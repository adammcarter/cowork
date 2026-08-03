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
        let document = try TOML.read("""
        executable = "/bin/x"
        prepend_exe_dir_to_path = true
        timeout_seconds = 1800
        """)

        #expect(document["executable"]?.string == "/bin/x")
        #expect(document["prepend_exe_dir_to_path"]?.boolean == true)
        #expect(document["timeout_seconds"]?.integer == 1800)
    }

    @Test func `reads an array of strings`() throws {
        let document = try TOML.read(#"args = ["run", "{task}", "--json"]"#)

        #expect(document["args"]?.strings == ["run", "{task}", "--json"])
    }

    @Test func `reads an array that wraps across lines`() throws {
        // Valid TOML and the natural way to write a long argv — claude's real
        // row is nine arguments, and a reader that broke on the wrap would
        // report a typo at a continuation line.
        let document = try TOML.read("""
        args = [
          "-p",
          "--output-format", "stream-json",
          "--verbose",
        ]
        """)

        #expect(document["args"]?.strings == ["-p", "--output-format", "stream-json", "--verbose"])
    }

    @Test func `reads an inline table`() throws {
        let document = try TOML.read(
            #"tool_args = { approval-policy = "never", sandbox = "danger-full-access" }"#)

        #expect(document["tool_args"]?.table?["approval-policy"]?.string == "never")
        #expect(document["tool_args"]?.table?["sandbox"]?.string == "danger-full-access")
    }

    @Test func `an array of anything but strings is not a string array`() throws {
        // Not "close enough" — a different value. Reading it as one would hand
        // a worker an argv the file never authorised.
        let document = try TOML.read("mixed = [\"a\", 1]")

        #expect(document["mixed"]?.strings == nil)
        #expect(document["mixed"]?.array?.count == 2)
    }

    // MARK: Tables

    @Test func `nests a dotted table header`() throws {
        let document = try TOML.read("""
        [cli.grok.env]
        GROK_CLAUDE_MCPS_ENABLED = "false"
        """)

        let environment = document["cli"]?.table?["grok"]?.table?["env"]?.table
        #expect(environment?["GROK_CLAUDE_MCPS_ENABLED"]?.string == "false")
    }

    @Test func `keeps sibling tables apart under one parent`() throws {
        let document = try TOML.read("""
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
        let document = try TOML.read("""
        # the whole line is a comment
        credential = "env:ANTHROPIC_API_KEY"   # a POINTER, never the secret itself
        """)

        #expect(document["credential"]?.string == "env:ANTHROPIC_API_KEY")
    }

    @Test(arguments: ["a#b", "#", "ends#", "#starts", "a # b"])
    func `a hash inside a string is a character the author wrote`(value: String) throws {
        let document = try TOML.read("key = \"\(value)\"")

        #expect(document["key"]?.string == value)
    }

    // MARK: Refusing rather than guessing — ADR 005 clause 3

    @Test func `refuses a duplicate table`() {
        // Two declarations of one table means the file says two things and the
        // reader picks one, which is a decision nobody made.
        #expect(throws: TOML.Malformed.duplicateTable("cli.x")) {
            try TOML.read("""
            [cli.x]
            executable = "/bin/one"

            [cli.x]
            executable = "/bin/two"
            """)
        }
    }

    @Test func `refuses a duplicate key in one table`() {
        #expect(throws: TOML.Malformed.duplicateKey(table: "", key: "executable")) {
            try TOML.read("""
            executable = "/bin/one"
            executable = "/bin/two"
            """)
        }
    }

    @Test func `refuses a table that would overwrite a value`() {
        // Found by review. One of them has to go, and choosing silently loses
        // whichever the reader happened to see first.
        #expect(throws: TOML.Malformed.tableOverwritesValue("cli")) {
            try TOML.read("""
            cli = "x"

            [cli.a]
            executable = "/bin/a"
            """)
        }
    }

    @Test func `an escaped quote is a character, not the end of the string`() throws {
        // Found by review: every scanner here counts quotes, so one escape
        // getting through unnoticed inverts the reader's idea of what is
        // inside a string and what is code.
        let document = try TOML.read(#"key = "a\"b"   # a comment"#)

        #expect(document["key"]?.string == #"a"b"#)
    }

    @Test func `an escaped backslash does not escape the quote after it`() throws {
        let document = try TOML.read(#"key = "ends with a backslash\\""#)

        #expect(document["key"]?.string == #"ends with a backslash\"#)
    }

    @Test func `a comma inside a string is not an element boundary`() throws {
        let document = try TOML.read(#"args = ["a,b", "c"]"#)

        #expect(document["args"]?.strings == ["a,b", "c"])
    }

    @Test func `refuses an unterminated string`() {
        #expect(throws: TOML.Malformed.unterminatedString(line: #"key = "unclosed"#)) {
            try TOML.read(#"key = "unclosed"#)
        }
    }

    @Test func `refuses a table header that is never closed`() {
        #expect(throws: TOML.Malformed.unclosedTableHeader(line: "[cli.x")) {
            try TOML.read("[cli.x")
        }
    }

    @Test func `refuses a line that is not a key and not a header`() {
        #expect(throws: TOML.Malformed.valueWithoutKey(line: "just some words")) {
            try TOML.read("just some words")
        }
    }

    @Test(arguments: ["1979-05-27T07:32:00Z", "3.14", "bare_word", "0x1F"])
    func `refuses a value shape it does not read`(value: String) {
        // Real TOML this reader does not do. Named rather than guessed at:
        // cowork's config uses none of it, and a reader that improvised here
        // would be inventing meaning.
        #expect(throws: TOML.Malformed.unreadableValue(key: "key", value: value)) {
            try TOML.read("key = \(value)")
        }
    }

    @Test func `refuses an array left open at the end of the file`() {
        #expect(throws: TOML.Malformed.unclosedValue(key: "args")) {
            try TOML.read("""
            args = [
              "run",
            """)
        }
    }

    @Test func `refuses a file it cannot read`() {
        #expect(throws: TOML.Malformed.unreadable(path: "/tmp/cowork-must-not-exist.toml")) {
            try TOML.read(contentsOf: "/tmp/cowork-must-not-exist.toml")
        }
    }

    // MARK: The real file

    @Test func `reads the real example configuration without refusing any of it`() throws {
        let document = try TOML.read(contentsOf: DescriptorTests.exampleConfigPath)

        #expect(document["cli"]?.table?.keys.sorted() == ["claude", "codex", "grok", "opencode"])
        #expect(document["provider"]?.table?.keys.sorted() == ["anthropic", "local"])
    }
}
