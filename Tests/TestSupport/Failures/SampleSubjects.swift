import CoworkContract
import Foundation

/// The ids a failure sample is about: real ones, so a sample is a real value.
public enum SampleSubjects {
  public static let dispatch = DispatchID("d_00000000000000000000000007") ?? {
    var generator = SystemRandomNumberGenerator()
    return DispatchID(minting: &generator, at: 7)
  }()

  public static let task = TaskID("task-sample-0000000007") ?? {
    preconditionFailure("SampleSubjects: the sample task id is not a task id")
  }()

  public static let note = TaskNote(
    task: task,
    dispatch: dispatch,
    watch: .launch,
    session: "session-sample",
    createdAt: Date(timeIntervalSince1970: 1000),
  )
}
