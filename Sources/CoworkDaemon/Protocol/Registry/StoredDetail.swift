import CoworkRecords

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#stored-detail-withheld
/// What a record keeps beside a stored word, left off the wire.
///
/// A refused launch and a settlement fault are stored as their word, with the
/// text beside it for the command line. A record is one type on disk and on
/// the socket, so the text is taken off here, where an answer becomes bytes,
/// and never off what is stored.
enum StoredDetail {
  static func withheld(_ result: RegistryResult) -> RegistryResult {
    switch result {
    case let .status(record):
      .status(withheld(record))
    case let .listed(token, records, next, refusals):
      .listed(token: token, records: records.map(withheld), nextOffset: next, refusals: refusals)
    case let .waited(.ended(ending)):
      .waited(.ended(ending.withoutDetail))
    case let .taskNote(note):
      .taskNote(withheld(note))
    default:
      result
    }
  }

  private static func withheld(_ record: Record) -> Record {
    var record = record
    record.ending = record.ending?.withoutDetail
    record.settlementFaultDetail = nil
    return record
  }

  private static func withheld(_ note: TaskNote) -> TaskNote {
    guard case let .completed(.ended(ending)) = note.progress else { return note }
    var note = note
    note.progress = .completed(.ended(ending.withoutDetail))
    return note
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#stored-detail-withheld
