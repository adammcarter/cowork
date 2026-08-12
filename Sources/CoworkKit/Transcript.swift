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
    ///
    /// **A different question from `redactions`, and it may never answer that
    /// one.** This says whether bytes had to be mangled to render them as text;
    /// that says whether a credential was taken out. A build that conflated the
    /// two would leave a reader unable to tell a removed secret from a byte
    /// that was never text.
    public let isValidText: Bool
    /// How many occurrences of a credential COWORK ITSELF RESOLVED were
    /// replaced in the bytes this text was derived from (ADR 006 clause 7,
    /// which asks for the replacement AND for the fact of it).
    ///
    /// Carried through from `CapturedSource` rather than recomputed here: the
    /// replacement happened before this text existed, and by now the marker is
    /// ordinary output that nothing could count.
    public let redactions: Int

    public var isComplete: Bool { droppedBytes == 0 }

    public init(text: String, droppedBytes: Int = 0, isValidText: Bool = true,
                redactions: Int = 0) {
        self.text = text
        self.droppedBytes = droppedBytes
        self.isValidText = isValidText
        self.redactions = redactions
    }

    enum CodingKeys: String, CodingKey {
        case text, droppedBytes, isValidText, redactions
    }

    /// ABSENT means a record written by a build that replaced nothing, and it
    /// is read as zero because zero is what such a build did. Any other reading
    /// would be cowork inventing a fact about evidence it never edited (ADR 001
    /// clause 7).
    public init(from decoder: any Decoder) throws {
        let stored = try decoder.container(keyedBy: CodingKeys.self)
        text = try stored.decode(String.self, forKey: .text)
        droppedBytes = try stored.decode(Int.self, forKey: .droppedBytes)
        isValidText = try stored.decode(Bool.self, forKey: .isValidText)
        redactions = try stored.decodeIfPresent(Int.self, forKey: .redactions) ?? 0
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
