import CoworkToolKit

enum BackendsSchema {
  static let value = WriteSchema.make(
    name: "backend_list",
    properties: [
      "backend": ["type": "string"],
    ],
    required: [],
  )
}
