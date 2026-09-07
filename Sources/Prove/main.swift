import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation

// A scratch executable: load the owner's real file through the new Config,
// launch the named row through the new launcher, print what happened.
let arguments = CommandLine.arguments
let rowID = arguments.count > 1 ? arguments[1] : "claude"
let task = arguments.count > 2 ? arguments[2] : "Reply with exactly the word PONG and nothing else."
let model = arguments.count > 3 ? arguments[3] : nil

let text = try String(contentsOfFile: NSHomeDirectory() + "/.cowork/config.toml", encoding: .utf8)
let document = try TOMLDocumentReader().read(text)
guard case let .loaded(configuration) = V1Loader().load(document) else {
  print("REFUSED:", V1Loader().load(document).refusals.map(\.message))
  exit(2)
}

print("loaded rows:", configuration.clis.keys.sorted())

let root = URL(fileURLWithPath: NSTemporaryDirectory())
  .appendingPathComponent("cowork-prove-\(getpid())")
let records = FileRecordStore(root: root)
let output = FileOutputStore(root: root)
let launcher = Launcher(
  configuration: configuration,
  records: records,
  output: output,
  spawner: ProcessSpawner(),
  credentials: ResolvedCredentials(
    file: CredentialFile(besides: NSHomeDirectory() + "/.cowork/config.toml"),
    environment: ProcessInfo.processInfo.environment,
  ),
  coworkExecutable: CommandLine.arguments[0],
)
var random = SystemRandomNumberGenerator()
let id = DispatchID(minting: &random, at: UInt64(Date().timeIntervalSince1970))
let request = LaunchRequest(
  id: id,
  intent: "Prove the new launcher on a real row",
  origin: Origin(session: "prove"),
  invocation: InvocationRequest(task: task, model: model),
)
let started = Date()
let handle = try await launcher.launch(request, as: rowID)
try await print("launched", id, "as", rowID, "record:", records.read(id)?.state as Any)
let ending = try await handle.settled()
print(
  "ended:",
  ending.state,
  "exit:",
  ending.exitStatus as Any,
  "after \(Int(Date().timeIntervalSince(started)))s",
)
let out = try await output.read(.stdout, of: id)
let err = try await output.read(.stderr, of: id)
print("stdout (\(out.bytes.count) bytes, sealed=\(out.sealed)):")
print(String(decoding: out.bytes.suffix(1500), as: UTF8.self))
if !err.bytes.isEmpty {
  print("stderr (\(err.bytes.count) bytes):")
  print(String(decoding: err.bytes.suffix(600), as: UTF8.self))
}

print("record on disk:", root.appendingPathComponent("dispatches/\(id.value)/record.json").path)
