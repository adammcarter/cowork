@testable import CoworkKit
import Testing

/// A row says WHICH format its program speaks when asked for its models, and
/// authors none of it.
///
/// The same contract `[cli.*.session]` keeps for a driver, and for the reason
/// ADR 007 clause 5 gives: configuration selects a reviewed identifier and
/// writes no grammar. So `[cli.*.models]` has exactly two keys — the source and
/// the arguments that make the program speak it — and every other spelling is
/// refused where the line was written rather than discovered on the first
/// `catalogue`.
///
/// A row that declares no `models` table is UNCHANGED, which is the half that
/// keeps every configuration already on a user's disk loading.
@Suite
struct ARowNamesWhichModelsFormatItSpeaksTests {

    private func row(_ body: String) -> String {
        """
        [cli.zen]
        executable = "/bin/sh"
        args = ["-c", "{task}"]
        task_delivery = "argv"
        \(body)
        """
    }

    // MARK: The selection a row makes

    @Test func `a row selecting a printed listing carries the source and its arguments`() throws {
        let configuration = try Configuration.read(source: row("""
            [cli.zen.models]
            source = "command_output"
            args = ["models"]
            """))
        let selection = try #require(configuration.backends["zen"]?.models,
                                     "the row declared a models table and the descriptor lost it")
        #expect(selection.source == ModelsSource.commandOutput)
        #expect(selection.arguments == ["models"])
    }

    @Test func `a row selecting a conversation carries the same two facts`() throws {
        let configuration = try Configuration.read(source: row("""
            [cli.zen.models]
            source = "stdio_jsonrpc_model_list"
            args = ["app-server"]
            """))
        let selection = try #require(configuration.backends["zen"]?.models)
        #expect(selection.source == ModelsSource.stdioJSONRPCModelList)
        #expect(selection.source.wire == .stdioJSONRPCModelList)
        #expect(selection.arguments == ["app-server"])
    }

    @Test func `an empty argument list is a decision and loads`() throws {
        // A program whose bare invocation lists its models. Present-and-empty
        // is what somebody wrote; absent is what they forgot, and the two get
        // different answers below.
        let configuration = try Configuration.read(source: row("""
            [cli.zen.models]
            source = "command_output"
            args = []
            """))
        #expect(configuration.backends["zen"]?.models?.arguments == [])
    }

    @Test func `a row declaring no models table declares no source`() throws {
        let configuration = try Configuration.read(source: row(""))
        #expect(configuration.backends["zen"] != nil)
        #expect(configuration.backends["zen"]?.models == nil)
    }

    // MARK: What a row may not author

    @Test func `a source outside the reviewed registry is refused by name`() throws {
        #expect(throws: Configuration.Invalid.unknownModelsSource(table: "cli.zen",
                                                                 named: "regex_lines")) {
            try Configuration.read(source: row("""
                [cli.zen.models]
                source = "regex_lines"
                args = ["models"]
                """))
        }
    }

    @Test func `a key this build does not read is refused where it was written`() throws {
        // The whole point of the closed set: `separator`, `strip`, `field` and
        // every other way to describe a shape are ways for a file to author the
        // reading of an answer. They fall out rather than being listed, so
        // nobody has to keep a list of everybody's imagination up to date.
        for key in ["separator", "strip", "field", "pattern", "column"] {
            #expect(throws: Configuration.Invalid.unknownKey(table: "cli.zen.models", key: key)) {
                try Configuration.read(source: row("""
                    [cli.zen.models]
                    source = "command_output"
                    args = ["models"]
                    \(key) = "x"
                    """))
            }
        }
    }

    @Test func `a models table naming no source is refused`() throws {
        #expect(throws: Configuration.Invalid.missingKey(table: "cli.zen.models", key: "source")) {
            try Configuration.read(source: row("""
                [cli.zen.models]
                args = ["models"]
                """))
        }
    }

    @Test func `a models table naming no arguments is refused`() throws {
        #expect(throws: Configuration.Invalid.missingKey(table: "cli.zen.models", key: "args")) {
            try Configuration.read(source: row("""
                [cli.zen.models]
                source = "command_output"
                """))
        }
    }

    @Test func `a source that is not a string is refused as a type`() throws {
        #expect(throws: Configuration.Invalid.wrongType(table: "cli.zen.models", key: "source",
                                                        wanted: "a string")) {
            try Configuration.read(source: row("""
                [cli.zen.models]
                source = 4
                args = ["models"]
                """))
        }
    }

    @Test func `arguments that are not a list of strings are refused as a type`() throws {
        #expect(throws: Configuration.Invalid.wrongType(table: "cli.zen.models", key: "args",
                                                        wanted: "a list of strings")) {
            try Configuration.read(source: row("""
                [cli.zen.models]
                source = "command_output"
                args = "models"
                """))
        }
    }

    // MARK: The registry itself

    @Test func `the registry is closed and answers by identifier`() {
        #expect(ModelsSource.named("command_output") == .commandOutput)
        #expect(ModelsSource.named("stdio_jsonrpc_model_list") == .stdioJSONRPCModelList)
        #expect(ModelsSource.named("COMMAND_OUTPUT") == nil)
        #expect(ModelsSource.named("") == nil)
        #expect(ModelsSource.reviewed.count == 2)
    }
}
