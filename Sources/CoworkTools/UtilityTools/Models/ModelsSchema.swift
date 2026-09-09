import CoworkToolKit

enum ModelsSchema {
  static let value = WriteSchema.make(
    name: "backend_models",
    properties: [
      "backend": ["type": "string"],
    ],
    required: [],
  )
}
