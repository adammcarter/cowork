enum ResumeSchema {
  static let value = WriteSchema.make(
    name: "dispatch_resume",
    properties: [
      "id": ["type": "string"],
      "task": ["type": "string"],
      "intent": ["type": "string"],
      "tags": ["type": "array"],
      "effort": ["type": "string"],
      "standing": ["type": "string"],
      "acknowledge_changed_backend": ["type": "object"],
    ],
    required: [
      "id",
      "task",
      "intent",
    ],
  )
}
