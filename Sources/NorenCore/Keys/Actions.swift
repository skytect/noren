// niri's action names (its config's `binds` and `niri msg action`) as Commands: what [keys] binds
// and `noren ACTION` runs. The names are niri's, so a binding reads as it would in niri's config;
// an action noren has no command for yet is no action, and is reported where it is bound. noren's
// own commands around the layout (special, pin, ...) keep their Request words (RequestCommand);
// `close` and `resize`, which went to AeroSpace before, are actions here.
import CoreGraphics

extension Command {
  /// The command action `words` name for `model`, nil for none: `["focus-workspace", "2"]` is
  /// `.layout(.focusWorkspace(1))`, workspaces counting from 1 as in niri.
  public init?(action words: [String], in model: Model) {
    guard let name = words.first else { return nil }
    let arguments = Array(words.dropFirst())
    if name == "resize" {
      guard let command = Self.resize(arguments, in: model) else { return nil }
      self = command
      return
    }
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
    default:
      return nil
    }
  }

  /// Whether `name` is an action's name, whatever its arguments and whatever is focused
  public static func isAction(_ name: String) -> Bool {
    plain[name] != nil
      || ["focus-workspace", "move-column-to-workspace", "mode", "resize"].contains(name)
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
    // `noren close`, as on the AeroSpace build
    "close": .closeWindow(nil),
  ]

  /// The resize keys (`resize left|right|up|down [POINTS]`, 20 points unless said): right and down
  /// make the focused column wider and its window taller, left and up narrower and shorter, from
  /// the size it is coming to. Nil with nothing focused.
  private static func resize(_ arguments: [String], in model: Model) -> Command? {
    guard (1...2).contains(arguments.count),
      let points = arguments.count == 2 ? Double(arguments[1]) : 20, points > 0,
      let window = model.layout.focusedWindow,
      let size = model.layout.placements(at: 0).first(where: { $0.window == window })?.target.size
    else { return nil }
    switch arguments[0] {
    case "left": return .layout(.setWidth(.fixed(size.width - points)))
    case "right": return .layout(.setWidth(.fixed(size.width + points)))
    case "up": return .layout(.setHeight(.fixed(size.height - points)))
    case "down": return .layout(.setHeight(.fixed(size.height + points)))
    default: return nil
    }
  }
}
