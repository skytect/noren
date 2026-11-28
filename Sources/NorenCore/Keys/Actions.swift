// niri's action names (its config's `binds` and `niri msg action`), and noren's own around the
// layout, as Commands: what [keys] binds and `noren ACTION` runs. The names are niri's, so a
// binding reads as it would in niri's config; an action noren has no command for yet is no
// action, and is reported where it is bound.

extension Command {
  /// The command action `words` name, nil for none: `["focus-workspace", "2"]` is
  /// `.layout(.focusWorkspace(1))`, workspaces counting from 1 as in niri.
  public init?(action words: [String]) {
    guard let name = words.first else { return nil }
    let arguments = Array(words.dropFirst())
    if arguments.isEmpty, let command = Self.plain[name] {
      self = command
      return
    }
    guard arguments.count == 1, let argument = arguments.first else { return nil }
    switch name {
    case "focus-workspace":
      guard let index = Int(argument), index >= 1 else { return nil }
      self = .layout(.focusWorkspace(index - 1))
    case "move-column-to-workspace":
      guard let index = Int(argument), index >= 1 else { return nil }
      self = .layout(.moveToWorkspace(index - 1))
    case "mode":
      self = .setMode(argument)
    case "special" where argument == "send":
      self = .moveToSpecial(nil)
    default:
      return nil
    }
  }

  /// The actions that take no argument
  private static let plain: [String: Command] = [
    "focus-column-left": .layout(.focus(.left)),
    "focus-column-right": .layout(.focus(.right)),
    "focus-window-or-workspace-down": .layout(.focus(.down)),
    "focus-window-or-workspace-up": .layout(.focus(.up)),
    "move-column-left": .layout(.move(.left)),
    "move-column-right": .layout(.move(.right)),
    "move-window-down-or-to-workspace-down": .layout(.move(.down)),
    "move-window-up-or-to-workspace-up": .layout(.move(.up)),
    "focus-monitor-left": .layout(.focusDisplay(.left)),
    "focus-monitor-right": .layout(.focusDisplay(.right)),
    "focus-monitor-up": .layout(.focusDisplay(.up)),
    "focus-monitor-down": .layout(.focusDisplay(.down)),
    "move-column-to-monitor-left": .layout(.moveToDisplay(.left)),
    "move-column-to-monitor-right": .layout(.moveToDisplay(.right)),
    "move-column-to-monitor-up": .layout(.moveToDisplay(.up)),
    "move-column-to-monitor-down": .layout(.moveToDisplay(.down)),
    "consume-or-expel-window-left": .layout(.consumeOrExpel(.left)),
    "consume-or-expel-window-right": .layout(.consumeOrExpel(.right)),
    "switch-preset-column-width": .layout(.cycleWidth(forward: true)),
    "switch-preset-column-width-back": .layout(.cycleWidth(forward: false)),
    "maximize-column": .layout(.setWidth(.proportion(1))),
    "fullscreen-window": .layout(.toggleFullscreen),
    "center-column": .layout(.centreColumn),
    "toggle-column-tabbed-display": .layout(.toggleTabbed),
    "toggle-window-floating": .toggleFloating(nil),
    "toggle-overview": .toggleOverview,
    "close-window": .closeWindow(nil),
    // noren's own, around the layout
    "special": .toggleSpecial,
    "pin": .toggleSticky(nil),
  ]
}
