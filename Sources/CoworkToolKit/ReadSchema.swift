package enum ReadSchema {
  package static func make(name: String, properties: JSON, required: JSON) -> JSON {
    [
      "name": .string(name),
      "description": .string("Read cowork dispatch facts through " + name + "."),
      "inputSchema": [
        "type": "object",
        "properties": properties,
        "required": required,
        "additionalProperties": false,
      ],
      "outputSchema": name == "dispatch_status" ? StatusContract.schema : ["type": "object"],
      "annotations": [
        "readOnlyHint": true,
        "destructiveHint": false,
        "idempotentHint": true,
        "openWorldHint": false,
      ],
    ]
  }
}
