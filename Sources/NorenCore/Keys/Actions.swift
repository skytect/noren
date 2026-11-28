// niri's action names (its config's `binds` and `niri msg action`) as Commands: what [keys] binds
// and `noren ACTION` runs. The names are niri's, so a binding reads as it would in niri's config;
// an action noren has no command for yet is no action, and is reported where it is bound. noren's
// own commands around the layout (special, pin, ...) keep their Request words (RequestCommand);
// `resize`, which went to AeroSpace before, is an action here.
//
// A few go past niri's, for keys that crossed displays on AeroSpace: the `...-or-monitor-...`
// actions go on to the display that way once there is no column, window or workspace left that
// way, and `focus-workspace` and `move-column-to-workspace` take a display as well as a number
// (the first display whose name has it in, any case, as AeroSpace matches monitors).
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
    if arguments.isEmpty, let (direction, moves) = Self.crossing[name] {
      self = Self.crossing(direction, moves: moves, in: model)
      return
    }
    if arguments.isEmpty, let (forward, carrying) = Self.steps[name] {
      guard let command = Command(.stepWorkspace(forward: forward, carrying: carrying), in: model)
      else { return nil }
      self = command
      return
    }
    switch (name, arguments.count) {
    case ("focus-workspace", 1), ("move-column-to-workspace", 1):
      guard let index = Int(arguments[0]), index >= 1 else { return nil }
      self = .layout(
        name == "focus-workspace" ? .focusWorkspace(index - 1) : .moveToWorkspace(index - 1))
    case ("focus-workspace", 2), ("move-column-to-workspace", 2):
      guard let index = Int(arguments[0]), index >= 1,
        let workspace = Self.workspace(index - 1, onDisplayNamed: arguments[1], in: model)
      else { return nil }
      if name == "focus-workspace" {
        self = .focusWorkspace(workspace)
      } else {
        guard let window = model.layout.focusedWindow else { return nil }
        self = .moveWindowToWorkspace(window, workspace)
      }
    case ("mode", 1):
      self = .setMode(arguments[0])
    default:
      return nil
    }
  }

  /// The actions that go on to the next display at the edge: which way, and whether they carry
  /// the focused window
  private static let crossing: [String: (Direction, moves: Bool)] = [
    "focus-column-or-monitor-left": (.left, false),
    "focus-column-or-monitor-right": (.right, false),
    "focus-window-or-workspace-or-monitor-up": (.up, false),
    "focus-window-or-workspace-or-monitor-down": (.down, false),
    "move-column-left-or-to-monitor-left": (.left, true),
    "move-column-right-or-to-monitor-right": (.right, true),
    "move-window-up-or-to-workspace-up-or-to-monitor-up": (.up, true),
    "move-window-down-or-to-workspace-down-or-to-monitor-down": (.down, true),
  ]

  /// The actions that step to the workspace above or below: whether down, and whether the focused
  /// column goes along
  private static let steps: [String: (forward: Bool, carrying: Bool)] = [
    "focus-workspace-up": (false, false),
    "focus-workspace-down": (true, false),
    "move-column-to-workspace-up": (false, true),
    "move-column-to-workspace-down": (true, true),
  ]

  /// Within the focused workspace while there is a column (left, right) or window (up, down) that
  /// way; up and down then go on through the workspaces, up as far as the top one and down as far
  /// as the last with windows; past those, to the display that way if there is one.
  private static func crossing(_ direction: Direction, moves: Bool, in model: Model) -> Command {
    let within: LayoutCommand = moves ? .move(direction) : .focus(direction)
    let layout = model.layout
    guard layout.displays.indices.contains(layout.focusedDisplay),
      layout.display(toward: direction) != nil
    else { return .layout(within) }
    let display = layout.displays[layout.focusedDisplay]
    let workspace = display.workspaces[display.activeWorkspace]
    let column =
      workspace.columns.indices.contains(workspace.activeColumn)
      ? workspace.columns[workspace.activeColumn] : nil
    let atEdge: Bool
    switch direction {
    case .left: atEdge = workspace.activeColumn <= 0
    case .right: atEdge = workspace.activeColumn >= workspace.columns.count - 1
    case .up: atEdge = (column?.activeTile ?? 0) <= 0 && display.activeWorkspace == 0
    case .down:
      let lastWithWindows = display.workspaces.lastIndex { !$0.isEmpty } ?? 0
      atEdge =
        (column.map { $0.activeTile >= $0.tiles.count - 1 } ?? true)
        && display.activeWorkspace >= lastWithWindows
    }
    guard atEdge, !workspace.focusesFloating else { return .layout(within) }
    return .layout(moves ? .moveToDisplay(direction) : .focusDisplay(direction))
  }

  /// Workspace `index` (from the top) of the first display whose name has `name` in it
  private static func workspace(_ index: Int, onDisplayNamed name: String, in model: Model)
    -> WorkspaceID?
  {
    let display = model.layout.displays.first {
      $0.id.raw.localizedCaseInsensitiveContains(name)
    }
    guard let workspaces = display?.workspaces, workspaces.indices.contains(index) else {
      return nil
    }
    return workspaces[index].id
  }

  /// Whether `name` is an action's name, whatever its arguments and whatever is focused
  public static func isAction(_ name: String) -> Bool {
    plain[name] != nil || crossing[name] != nil || steps[name] != nil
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
