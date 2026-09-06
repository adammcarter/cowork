import CoworkConfig
import Foundation

/// The one shaper. `argv` feeds nothing; `stdin_raw` feeds the task's bytes as
/// they are; `stdin_json_stream_user` feeds one JSON object per line in the
/// stream-json shape a user turn has, with the task as its text.
public struct StdinShaper: StdinShaping {
  public init() {}

  public func shape(_ task: String, as delivery: TaskDelivery) -> Data? {
    switch delivery {
    case .argv:
      return nil
    case .stdinRaw:
      return Data(task.utf8)
    case .stdinJSONStreamUser:
      let message: [String: Any] = [
        "type": "user",
        "message": ["role": "user", "content": task],
      ]
      // The keys are fixed and the only free text is the task, which
      // JSONSerialization escapes; an empty Data is impossible here.
      let line = (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ??
        Data()
      return line + Data("\n".utf8)
    }
  }
}
