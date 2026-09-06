//: @use-case:workers.stdin.stream_json_delivery_feeds_one_user_message_per_line
import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The task becomes the bytes a row's stdin takes, or nothing when the task
/// went into argv.
@Suite("workers.stdin.stream_json_delivery_feeds_one_user_message_per_line")
struct StreamJsonDeliveryFeedsOneUserMessagePerLineTests {
  let shaper: any StdinShaping = StdinShaper()

  @Test func `stream-json delivery feeds one user message per line`() throws {
    let data = try #require(shaper.shape("say hi", as: .stdinJSONStreamUser))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.hasSuffix("\n"))
    #expect(text.filter { $0 == "\n" }.count == 1, "one line, however long the task")
    let object = try JSONSerialization
      .jsonObject(with: Data(text.dropLast().utf8)) as? [String: Any]
    #expect(object?["type"] as? String == "user")
    let message = object?["message"] as? [String: Any]
    #expect(message?["role"] as? String == "user")
    #expect(message?["content"] as? String == "say hi")
  }

  @Test(arguments: Hostile.strings)
  func `stream-json delivery survives any task, newlines included, as one line`(
    task: String,
  ) throws {
    let data = try #require(shaper.shape(task, as: .stdinJSONStreamUser))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.filter { $0 == "\n" }.count == 1, "\(task.debugDescription)")
    let object = try JSONSerialization
      .jsonObject(with: Data(text.dropLast().utf8)) as? [String: Any]
    let message = object?["message"] as? [String: Any]
    #expect(message?["content"] as? String == task)
  }

  @Test func `the stream-json line is byte-stable across runs`() {
    let first = shaper.shape("t", as: .stdinJSONStreamUser)
    let second = shaper.shape("t", as: .stdinJSONStreamUser)
    #expect(first == second)
    #expect(first
      .map { String(decoding: $0, as: UTF8.self) } ==
      "{\"message\":{\"content\":\"t\",\"role\":\"user\"},\"type\":\"user\"}\n")
  }
}

//: @use-case:end workers.stdin.stream_json_delivery_feeds_one_user_message_per_line
