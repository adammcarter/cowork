/// Why a resource request was refused, in the JSON-RPC code and the words the
/// client is sent. Both servers send exactly these.
package struct ResourceRefusal: Error, Equatable {
  package let code: Int64
  package let message: String

  package init(
    code: Int64,
    message: String,
  ) {
    self.code = code
    self.message = message
  }
}
