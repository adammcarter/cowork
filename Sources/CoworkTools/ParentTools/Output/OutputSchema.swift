import CoworkToolKit

enum OutputSchema {
  static let value = WriteSchema.make(
    name: "dispatch_output",
    family: .parent,
    description: """
    Read bounded output pages. max_bytes is 1..1048576 (default 65536); view defaults to
    bytes. Returns id, state, served, source, offset, dropped-bytes, bytes-evicted, sealed,
    byte-count, encoding, content-encoding and optional cursor. Byte view has one base64
    payload named content; text view has text and replaced. content is a result key, not an
    argument.
    """,
    properties: [
      "id": ["type": "string"],
      "source": [
        "type": "string",
        "enum": [
          "stdout",
          "stderr",
          "teardown",
        ],
      ],
      "cursor": ["type": "string"],
      "max_bytes": ["type": "integer"],
      "view": [
        "type": "string",
        "enum": [
          "bytes",
          "text",
        ],
      ],
    ],
    required: [
      "id",
      "source",
    ],
  )
}
