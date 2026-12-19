import CoworkToolKit

enum CancelSchema {
  static let value = WriteSchema.make(
    name: "dispatch_cancel",
    family: .parent,
    description: """
    Cancel a dispatch. Returns durable status fields including id and state; cancelling an
    already ended dispatch preserves its ending.
    """,
    properties: [
      "id": ["type": "string"],
    ],
    required: ["id"],
  )
}
