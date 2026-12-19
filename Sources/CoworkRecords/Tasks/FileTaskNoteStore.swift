import CoworkContract
import CoworkFiles
import Foundation

/// Task notes as files: `<root>/tasks/<task>/note.json`, owner-only, written
/// whole and renamed into place like a record. Kept as records are kept.
public actor FileTaskNoteStore: TaskNoteStoring {
  public let root: URL
  private let encoder: JSONEncoder
  private let decoder: JSONDecoder
  private let inspecting: any FileStatusReading

  public init(
    root: URL,
    inspecting: any FileStatusReading = KernelFileStatus(),
  ) {
    self.root = root
    self.inspecting = inspecting
    encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = RecordDates.encoding
    decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
  }

  public func create(_ note: TaskNote) async throws(TaskNoteFailure) {
    do {
      try FilePermissions.createDirectories(at: tasks)
    } catch {
      throw .unwritable(note.task, "\(error)")
    }
    // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#kept-beside-the-records
    // Creating the directory is the claim, as it is for a record.
    do {
      try FilePermissions.createDirectory(at: directory(note.task))
    } catch CocoaError.fileWriteFileExists {
      guard let kept = try snapshot(note.task) else {
        throw .unwritable(note.task, "a note directory holds no note")
      }
      throw .alreadyNoted(kept)
    } catch {
      throw .unwritable(note.task, "\(error)")
    }
    try write(note)
    // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#kept-beside-the-records
  }

  public func read(_ task: TaskID) async throws(TaskNoteFailure) -> TaskNote? {
    try snapshot(task)
  }

  /// Read and write with no suspension between them: the actor admits no
  /// other ending in between.
  public func settle(
    _ task: TaskID,
    as progress: TaskProgress,
  ) async throws(TaskNoteFailure) -> TaskNote {
    guard let kept = try snapshot(task) else { throw .unknown(task) }
    let settled = try kept.settled(as: progress)
    if settled != kept {
      try write(settled)
    }
    return settled
  }

  private var tasks: URL {
    root.appendingPathComponent("tasks", isDirectory: true)
  }

  private func directory(_ task: TaskID) -> URL {
    tasks.appendingPathComponent(task.value, isDirectory: true)
  }

  private func snapshot(_ task: TaskID) throws(TaskNoteFailure) -> TaskNote? {
    let path = directory(task).appendingPathComponent("note.json")
    do {
      guard let data = try TrustedRecordFile(url: path, inspecting: inspecting).read()
      else { return nil }
      return try decoder.decode(TaskNote.self, from: data)
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch {
      throw .unreadable(task, "\(error)")
    }
  }

  private func write(_ note: TaskNote) throws(TaskNoteFailure) {
    let path = directory(note.task).appendingPathComponent("note.json")
    do {
      try AtomicRecordFile(url: path).write(encoder.encode(note))
    } catch {
      throw .unwritable(note.task, "\(error)")
    }
  }
}
