/// A daemon that greeted with something other than serving, when the caller
/// did not ask to keep the greeting. The front door says it as its own
/// introduction failure; the client only carries what the daemon said.
public struct GreetingRefusal: Error, Equatable, Sendable {
  public let greeting: Greeting

  public init(greeting: Greeting) {
    self.greeting = greeting
  }
}
