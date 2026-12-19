import Foundation

/// Retains the existing whole-second ISO spelling. Fractions use Date's native
/// reference-epoch Double, avoiding the precision lost by both ISO8601's default
/// formatter and a conversion through milliseconds or the Unix epoch.
enum RecordDates {
  static let encoding = JSONEncoder.DateEncodingStrategy.custom { date, encoder in
    var container = encoder.singleValueContainer()
    let seconds = date.timeIntervalSinceReferenceDate
    if seconds.rounded(.down) == seconds {
      try container.encode(date.ISO8601Format())
    } else {
      try container.encode(seconds)
    }
  }

  static let decoding = JSONDecoder.DateDecodingStrategy.custom { decoder in
    let container = try decoder.singleValueContainer()
    if let seconds = try? container.decode(Double.self) {
      return Date(timeIntervalSinceReferenceDate: seconds)
    }
    let text = try container.decode(String.self)
    if let date = ISO8601DateFormatter().date(from: text) {
      return date
    }
    throw DecodingError.dataCorruptedError(
      in: container,
      debugDescription: "Invalid record date: \(text)",
    )
  }
}
