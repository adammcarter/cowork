import CoworkToolKit

package protocol ResourceServing: Sendable {
  var templates: JSON { get }
  func list(_ params: JSON, id: RPCID) async -> JSON
  func read(_ params: JSON, id: RPCID) async -> JSON
}
