import Foundation

/// One JSON-RPC message to send.
enum Message {
    case request(id: Int, method: String, params: [String: Any] = [:])
    case notification(method: String)

    /// The handshake every session opens with.
    static var initialize: Message { .request(
        id: 1, method: "initialize",
        params: ["protocolVersion": "2025-06-18",
                 "capabilities": [:],
                 "clientInfo": ["name": "tests", "version": "1"]]) }

    var line: [String: Any] {
        switch self {
        case .request(let id, let method, let params):
            ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        case .notification(let method):
            ["jsonrpc": "2.0", "method": method]
        }
    }
}

enum ClientError: Error { case binaryNotFound, badReply(String) }

/// Runs the built `cowork`, sends `messages`, and returns each reply's `result`
/// keyed by request id.
func ask(_ messages: [Message], arguments: [String] = []) throws -> [Int: [String: Any]] {
    let binary = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // coworkTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // package root
        .appendingPathComponent(".build/debug/cowork")
    guard FileManager.default.isExecutableFile(atPath: binary.path) else {
        throw ClientError.binaryNotFound
    }

    let cowork = Process()
    cowork.executableURL = binary
    cowork.arguments = arguments
    let stdin = Pipe(), stdout = Pipe()
    cowork.standardInput = stdin
    cowork.standardOutput = stdout
    cowork.standardError = FileHandle.nullDevice
    try cowork.run()

    for message in messages {
        var line = try JSONSerialization.data(withJSONObject: message.line)
        line.append(0x0A)
        stdin.fileHandleForWriting.write(line)
    }

    // Read until every request has an answer, rather than closing stdin and reading
    // to EOF: cowork shuts down when its input closes, and messages still in flight
    // go unanswered. Waiting for the replies we asked for is also what makes a
    // missing one a hang the deadline catches, rather than a silently empty result.
    var replies: [Int: [String: Any]] = [:]
    var pending = Set(messages.compactMap { message -> Int? in
        if case .request(let id, _, _) = message { return id } else { return nil }
    })
    var buffer = Data()
    let deadline = Date().addingTimeInterval(10)
    while !pending.isEmpty, Date() < deadline {
        let chunk = stdout.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = reply["id"] as? Int
            else { throw ClientError.badReply(String(decoding: line, as: UTF8.self)) }
            replies[id] = reply["result"] as? [String: Any] ?? reply["error"] as? [String: Any]
            pending.remove(id)
        }
    }

    cowork.terminate()
    cowork.waitUntilExit()
    return replies
}
