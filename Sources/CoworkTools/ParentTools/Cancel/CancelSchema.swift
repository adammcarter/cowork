import CoworkToolKit

enum CancelSchema {
  static let value = WriteSchema.make(
    name: "dispatch_cancel",
    properties: [
      "id": ["type": "string"],
    ],
    required: ["id"],
  )
}
