// What the `noren` command asks of the running app, for the parts that keep state between key
// presses: the command posts the request's words as a distributed notification
// (Request.notification), and the app hands the request to every part.

/// A request from the `noren` command to the running app.
public enum Request: Equatable, Sendable {
  /// Shows the special workspace's windows over the focused workspace, or hides them again
  case toggleSpecial
  /// Puts the focused window in the special workspace, or takes it back out
  case sendToSpecial
  /// Pins the focused window to every workspace, or unpins it
  case togglePin

  /// The distributed notification a request travels as, its words as the object
  public static let notification = "local.noren.request"

  /// The request `noren ARGUMENTS` makes, nil for none
  public init?(arguments: [String]) {
    switch arguments {
    case ["special"]: self = .toggleSpecial
    case ["special", "send"]: self = .sendToSpecial
    case ["pin"]: self = .togglePin
    default: return nil
    }
  }

  /// The command's words for the request
  public var arguments: [String] {
    switch self {
    case .toggleSpecial: ["special"]
    case .sendToSpecial: ["special", "send"]
    case .togglePin: ["pin"]
    }
  }
}
