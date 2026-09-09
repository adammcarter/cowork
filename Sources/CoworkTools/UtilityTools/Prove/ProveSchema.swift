import CoworkToolKit

enum ProveSchema {
  static let value = WriteSchema.make(
    name: "backend_prove",
    properties: [
      "backend": ["type": "string"],
    ],
    required: ["backend"],
  )
}
