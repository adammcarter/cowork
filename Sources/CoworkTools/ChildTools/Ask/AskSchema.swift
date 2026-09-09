import CoworkToolKit

enum AskSchema {
  static let value = WriteSchema.make(
    name: "ask_parent",
    properties: [
      "question": ["type": "string"],
    ],
    required: ["question"],
  )
}
