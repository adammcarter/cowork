import CoworkToolKit

enum OutputSchema {
  static let value = WriteSchema.make(
    name: "dispatch_output",
    family: .parent,
    description: """
    Read bounded output pages. max_bytes is 1..1048576 (default 65536); view defaults to
    bytes. To read the end of a long output, such as its last lines, pass from: end: the
    page is the last max_bytes, and offset says where they start. To read on, pass back
    the cursor an answer returned; never write a cursor yourself. Returns id, state, served,
    source, offset, dropped-bytes, bytes-evicted, sealed, byte-count, encoding,
    content-encoding and optional cursor. Byte view has one base64 payload named content;
    text view has text and replaced. content is a result key, not an argument.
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
      "cursor": [
        "type": "string",
        "description": """
        Only a cursor copied from an earlier dispatch_output answer, to read the next page. \
        Omit it to start; use from: end, not a cursor, to read the end.
        """,
      ],
      "from": [
        "type": "string",
        "enum": ["start", "end"],
        "description": """
        Where a page starts without a cursor: start (default) reads from the first kept \
        byte; end reads the last max_bytes.
        """,
      ],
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
