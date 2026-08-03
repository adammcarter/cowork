import Foundation

/// How much of what a worker said is kept, and which end.
///
/// **The tail, not the head.** Truncation used to keep the first bytes. A
/// worker that echoes its own prompt — several do — therefore filled the whole
/// budget with the caller's own words and dropped the failure, which is at the
/// END of the output essentially by definition. Measured on a real failure in
/// the build being replaced: the caller saw their prompt and none of the error.
///
/// One place rather than three call sites, because three call sites is how the
/// same mistake lived in three files.
public struct Transcript: Equatable, Sendable, Codable {
    /// What was kept.
    public let text: String
    /// Bytes that did not fit. Zero means everything is here — loss is never
    /// silent (ADR 020 clause 5).
    public let droppedBytes: Int
    /// False when the bytes were not valid text and characters had to be
    /// replaced to render them. Marked rather than quietly substituted, because
    /// lossy replacement without a marker is what ADR 020 clause 9 forbids.
    public let isValidText: Bool

    public var isComplete: Bool { droppedBytes == 0 }

    public init(text: String, droppedBytes: Int = 0, isValidText: Bool = true) {
        self.text = text
        self.droppedBytes = droppedBytes
        self.isValidText = isValidText
    }

    /// Default retention budget, in bytes.
    public static let budget = 2000

    /// Keep the tail of `output` within `budget`, saying how much was lost and
    /// whether the bytes were text at all.
    public static func keeping(_ output: Data, budget: Int = Transcript.budget) -> Transcript {
        guard output.count > budget else {
            return rendering(output, droppedBytes: 0)
        }

        // Walk forward from the budget boundary to the next character start, so
        // a budget landing mid-character drops that character rather than
        // handing back a mangled one (ADR 020 clause 9).
        var start = output.index(output.endIndex, offsetBy: -budget)
        while start < output.endIndex, output[start] & 0xC0 == 0x80 {
            start = output.index(after: start)
        }

        return rendering(output[start...],
                         droppedBytes: output.distance(from: output.startIndex, to: start))
    }

    /// Decode strictly first: bytes that are not text are still rendered, but
    /// the replacement is recorded rather than passed off as what the worker
    /// said.
    private static func rendering(_ bytes: some Collection<UInt8>, droppedBytes: Int) -> Transcript {
        // A strict decode returns nil for bytes that are not text; the lossy
        // one always succeeds. Trying strict first is what lets the difference
        // be reported rather than swallowed.
        if let valid = String(bytes: bytes, encoding: .utf8) {
            return Transcript(text: valid, droppedBytes: droppedBytes)
        }
        return Transcript(text: String(decoding: bytes, as: UTF8.self),
                          droppedBytes: droppedBytes, isValidText: false)
    }
}
