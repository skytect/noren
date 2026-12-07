// What the `noren` command asks of the running app, for the parts that keep state between key
// presses: the command posts the request's words as a distributed notification
// (Request.notification), and the app hands the request to every part.

/// A request from the `noren` command to the running app.
public enum Request: Equatable, Sendable {
  /// Shows the special workspace's windows over the focused workspace, or hides them again
  case toggleSpecial
  /// Puts the focused window in the special workspace, or takes it back out
  case sendToSpecial
  /// The app (a bundle id) was just asked to open something (`noren special open`): its next
  /// window, or the window of its own it focuses instead, shows in the special workspace, put
  /// there before it is ever seen tiled
  case expectSpecialWindow(app: String)
  /// Pins the focused window to every workspace, or unpins it
  case togglePin
  /// Puts a letter on each window on screen, to focus one by typing it; again, takes them away
  case toggleHints
  /// Shows every workspace with windows, to go to one by clicking it or typing its name; again,
  /// takes it away
  case toggleOverview
  /// Goes to the next workspace with windows on the focused screen, or the one before; carrying
  /// the focused window along, and then also to the first empty workspace after the last used one
  case stepWorkspace(forward: Bool, carrying: Bool)
  /// The app (a bundle id) was just asked for a new window, by a key that opens one: its next
  /// window is the person's, however long the app takes to open it (ExpectedWindows)
  case expectWindow(app: String)
  /// Shows or hides the notes panel, or opens a note in it
  case notes(NotesRequest)

  /// The distributed notification a request travels as, its words as the object
  public static let notification = "local.noren.request"

  /// The request `noren ARGUMENTS` makes, nil for none
  public init?(arguments: [String]) {
    switch arguments {
    case ["special"]: self = .toggleSpecial
    case ["special", "send"]: self = .sendToSpecial
    case let words
    where words.count == 3 && words[0...1] == ["special", "expect"] && !words[2].isEmpty:
      self = .expectSpecialWindow(app: words[2])
    case ["pin"]: self = .togglePin
    case ["hints"]: self = .toggleHints
    case ["overview"]: self = .toggleOverview
    case ["workspace", "next"]: self = .stepWorkspace(forward: true, carrying: false)
    case ["workspace", "prev"]: self = .stepWorkspace(forward: false, carrying: false)
    case ["workspace", "next", "move"]: self = .stepWorkspace(forward: true, carrying: true)
    case ["workspace", "prev", "move"]: self = .stepWorkspace(forward: false, carrying: true)
    case let words where words.count == 2 && words[0] == "expect" && !words[1].isEmpty:
      self = .expectWindow(app: words[1])
    case ["notes"]: self = .notes(.toggle)
    case ["notes", "new"]: self = .notes(.new)
    case ["notes", "scratch"]: self = .notes(.scratch)
    case let words
    where words.count == 3 && words[0...1] == ["notes", "open"] && NotesStore.isID(words[2]):
      self = .notes(.open(id: words[2]))
    default: return nil
    }
  }

  /// The command's words for the request
  public var arguments: [String] {
    switch self {
    case .toggleSpecial: ["special"]
    case .sendToSpecial: ["special", "send"]
    case .expectSpecialWindow(let app): ["special", "expect", app]
    case .togglePin: ["pin"]
    case .toggleHints: ["hints"]
    case .toggleOverview: ["overview"]
    case .stepWorkspace(let forward, let carrying):
      ["workspace", forward ? "next" : "prev"] + (carrying ? ["move"] : [])
    case .expectWindow(let app): ["expect", app]
    case .notes(.toggle): ["notes"]
    case .notes(.new): ["notes", "new"]
    case .notes(.scratch): ["notes", "scratch"]
    case .notes(.open(let id)): ["notes", "open", id]
    }
  }
}

/// What `noren notes` asks of the notes panel.
public enum NotesRequest: Equatable, Sendable {
  /// Shows the panel with the note last open, or hides it
  case toggle
  /// Shows the panel with a new, empty note
  case new
  /// Shows the panel with the scratch note, which empties when the panel hides
  case scratch
  /// Shows the panel with the note `id`
  case open(id: String)
}
