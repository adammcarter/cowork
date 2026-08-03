import CoworkKit
import Foundation
import MCP

// The thin layer. Everything here is translation: MCP request in, CoworkKit
// call, MCP result out. Meaning lives in CoworkKit — nothing in this file
// decides anything, and a rule that appeared here rather than there would be a
// rule no test below the transport could reach.

let home = FileManager.default.homeDirectoryForCurrentUser
let configurationPath = ProcessInfo.processInfo.environment["COWORK_CONFIG"]
    ?? home.appendingPathComponent(".cowork/config.toml").path
let recordsPath = ProcessInfo.processInfo.environment["COWORK_RECORDS"]
    ?? home.appendingPathComponent(".cowork/dispatches").path

/// Configuration is read once, before any tool is served (ADR 005 clause 2).
/// A configuration cowork cannot read is a reason to refuse service, never a
/// reason to serve a narrower set of backends and say nothing about it.
let configuration: Configuration
do {
    configuration = try Configuration.read(contentsOf: configurationPath)
} catch {
    FileHandle.standardError.write(Data("cowork: \(configurationPath): \(error)\n".utf8))
    exit(78)   // EX_CONFIG
}

/// The store is created before any tool is served too. A records directory
/// cowork cannot make is a dispatch it could never write down, and finding that
/// out on the first call would mean accepting work it cannot record.
let records: FileSystemDispatchRecords
do {
    records = try FileSystemDispatchRecords(root: URL(fileURLWithPath: recordsPath))
} catch {
    FileHandle.standardError.write(Data("cowork: \(recordsPath): \(error)\n".utf8))
    exit(73)   // EX_CANTCREAT
}
let dispatcher = Dispatcher(configuration: configuration, records: records)
let status = Status(records: records)

let server = Server(
    name: "cowork",
    version: "0.0.1",
    capabilities: .init(tools: .init())
)

await server.withMethodHandler(ListTools.self) { _ in
    ListTools.Result(tools: [
        Tool(name: "dispatch",
             description: """
             Give a task to a configured backend and get an identifier back. \
             The identifier names the dispatch; what it came to is read with \
             `status`.
             """,
             inputSchema: .object([
                 "type": .string("object"),
                 "properties": .object([
                     "task": .object([
                         "type": .string("string"),
                         "description": .string("The work to do."),
                     ]),
                     "backend": .object([
                         "type": .string("string"),
                         "description": .string("A configured backend, by name."),
                     ]),
                     "workspace": .object([
                         "type": .array([.string("string"), .string("null")]),
                         "description": .string(
                             "A directory the worker may work in, or null for unconfined."),
                     ]),
                 ]),
                 // ADR 016 clause 2: `workspace` is REQUIRED and may be null.
                 // Unconfined has to be asked for. Letting it be omitted would
                 // make the widest grant the one you get by saying nothing.
                 "required": .array([.string("task"), .string("backend"),
                                     .string("workspace")]),
                 "additionalProperties": .bool(false),
             ])),
        Tool(name: "status",
             description: """
             What cowork knows about one dispatch: its state, how it ended, and \
             what has NOT been checked.
             """,
             inputSchema: .object([
                 "type": .string("object"),
                 "properties": .object([
                     "id": .object([
                         "type": .string("string"),
                         "description": .string("A dispatch identifier."),
                     ]),
                 ]),
                 "required": .array([.string("id")]),
                 "additionalProperties": .bool(false),
             ])),
    ])
}

/// A tool's answer when it did not work.
///
/// Refusals and faults both arrive as `isError`, because the protocol has no
/// third thing — but the MESSAGE keeps them apart, and every message here is
/// the one CoworkKit already wrote. Rewriting it at this layer would be this
/// file deciding something.
/// `kind` is one stable word — `refused` or `fault` — so a client can branch
/// on the difference the ADRs draw without parsing English. The protocol has
/// only "this is an error"; the tag is what carries the rest.
func failed(_ kind: String, _ message: String) -> CallTool.Result {
    CallTool.Result(content: [.text(text: "\(kind): \(message)",
                                    annotations: nil, _meta: nil)], isError: true)
}

func succeeded(_ message: String) -> CallTool.Result {
    CallTool.Result(content: [.text(text: message, annotations: nil, _meta: nil)], isError: false)
}

func dispatched(_ arguments: [String: Value]) -> CallTool.Result {
    guard case let .string(task)? = arguments["task"] else {
        return failed("refused", "dispatch needs a task, as a string")
    }
    guard case let .string(backend)? = arguments["backend"] else {
        return failed("refused", "dispatch needs a backend, as a string")
    }
    // Required and nullable (ADR 016 clause 2). Unconfined must be ASKED for:
    // anything else — absent, a number, an object — is refused rather than
    // read as one, because the fallback here is the widest grant there is and
    // nobody should reach it by accident.
    let workspace: Workspace
    switch arguments["workspace"] {
    case let .string(path)?: workspace = .granted(path: path)
    case .null?: workspace = .unconfined
    default:
        return failed("refused",
                      "dispatch needs a workspace: a path, or null for unconfined")
    }

    do {
        return succeeded(try dispatcher.dispatch(task: task, backend: backend,
                                                 workspace: workspace).value)
    } catch {
        return failed(error.kind, error.message)
    }
}

func reported(_ arguments: [String: Value]) -> CallTool.Result {
    guard case let .string(value)? = arguments["id"] else {
        return failed("refused", "status needs an id, as a string")
    }
    do {
        // The rendering is CoworkKit's, so what a caller is told is decided
        // where it can be tested without a transport.
        return succeeded(try status.of(value).rendered)
    } catch let refusal as Status.Refused {
        switch refusal {
        case let .noSuchDispatch(id): return failed("refused", "no such dispatch: \(id.value)")
        }
    } catch {
        return failed("fault", "the dispatch could not be read: \(error)")
    }
}

await server.withMethodHandler(CallTool.self) { request in
    switch request.name {
    case "dispatch": dispatched(request.arguments ?? [:])
    case "status": reported(request.arguments ?? [:])
    // Named, so a caller sees which tool they asked for rather than a bare
    // "unknown method" from the transport.
    default: failed("refused", "no such tool: \(request.name)")
    }
}

try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
