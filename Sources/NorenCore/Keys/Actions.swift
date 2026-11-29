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
  /// The command action `words` name for `model`, nil for none or for one that does not apply now
  /// (a resize with nothing focused): `["focus-workspace", "2"]` is `.layout(.focusWorkspace(1))`,
  /// workspaces counting from 1 as in niri.
  public init?(action words: [String], in model: Model) {
    guard let name = words.first else { return nil }
    let arguments = Array(words.dropFirst())
    let command: Command?
    if arguments.isEmpty, let plain = Self.plain[name] {
      command = plain
    } else if arguments.isEmpty, let focused = Self.focused[name] {
      command = focused(Focused(model))
    } else {
      command = Self.withArguments(name, arguments, Focused(model))
    }
    guard let command else { return nil }
    self = command
  }

  /// Whether `name` is an action's name, whatever its arguments and whatever is focused
  public static func isAction(_ name: String) -> Bool {
    plain[name] != nil || focused[name] != nil || takingArguments.contains(name)
  }

  /// The actions that take no argument and need nothing focused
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
    "move-workspace-up": .layout(.moveWorkspace(by: -1)),
    "move-workspace-down": .layout(.moveWorkspace(by: 1)),
    "consume-or-expel-window-left": .layout(.consumeOrExpel(.left)),
    "consume-or-expel-window-right": .layout(.consumeOrExpel(.right)),
    "switch-preset-column-width": .layout(.cycleWidth(forward: true)),
    "switch-preset-column-width-back": .layout(.cycleWidth(forward: false)),
    "maximize-column": .layout(.toggleFullWidth),
    "reset-window-height": .layout(.resetHeight),
    "fullscreen-window": .layout(.toggleFullscreen),
    "center-column": .layout(.centreColumn),
    "toggle-column-tabbed-display": .layout(.toggleTabbed),
    "toggle-window-floating": .toggleFloating(nil),
    "toggle-overview": .toggleOverview,
    "close-window": .closeWindow(nil),
  ]

  /// The actions that take no argument and depend on what is focused
  private static let focused: [String: @Sendable (Focused) -> Command?] = [
    "focus-column-or-monitor-left": { crossing(.left, moves: false, $0) },
    "focus-column-or-monitor-right": { crossing(.right, moves: false, $0) },
    "focus-window-or-workspace-or-monitor-up": { crossing(.up, moves: false, $0) },
    "focus-window-or-workspace-or-monitor-down": { crossing(.down, moves: false, $0) },
    "move-column-left-or-to-monitor-left": { crossing(.left, moves: true, $0) },
    "move-column-right-or-to-monitor-right": { crossing(.right, moves: true, $0) },
    "move-window-up-or-to-workspace-up-or-to-monitor-up": { crossing(.up, moves: true, $0) },
    "move-window-down-or-to-workspace-down-or-to-monitor-down": {
      crossing(.down, moves: true, $0)
    },
    "focus-workspace-up": {
      Command(.stepWorkspace(forward: false, carrying: false), in: $0.model)
    },
    "focus-workspace-down": {
      Command(.stepWorkspace(forward: true, carrying: false), in: $0.model)
    },
    "move-column-to-workspace-up": {
      Command(.stepWorkspace(forward: false, carrying: true), in: $0.model)
    },
    "move-column-to-workspace-down": {
      Command(.stepWorkspace(forward: true, carrying: true), in: $0.model)
    },
    "focus-column-first": {
      ($0.workspace?.columns.first?.activeWindow).map { .layout(.activate($0)) }
    },
    "focus-column-last": {
      ($0.workspace?.columns.last?.activeWindow).map { .layout(.activate($0)) }
    },
    "move-column-to-first": { focused in
      focused.workspace.map { .layout(.moveColumn(by: -$0.activeColumn)) }
    },
    "move-column-to-last": { focused in
      focused.workspace.map { .layout(.moveColumn(by: $0.columns.count - 1 - $0.activeColumn)) }
    },
    "switch-focus-between-floating-and-tiling": { focused in
      guard let workspace = focused.workspace else { return nil }
      let window =
        workspace.focusesFloating
        ? focused.column?.activeWindow : workspace.floating.last?.window
      return window.map { .layout(.activate($0)) }
    },
  ]

  private static let takingArguments: Set = [
    "focus-workspace", "move-column-to-workspace", "set-column-width", "set-window-height",
    "resize", "mode", "focus-window",
  ]

  private static func withArguments(_ name: String, _ arguments: [String], _ focused: Focused)
    -> Command?
  {
    switch (name, arguments.count) {
    // niri's `focus-window --id`: the window by its id, as `noren windows` lists it
    case ("focus-window", 1):
      guard let id = UInt32(arguments[0]) else { return nil }
      return .focusWindow(id)
    case ("focus-workspace", 1):
      guard let index = Int(arguments[0]), index >= 1 else { return nil }
      return .layout(.focusWorkspace(index - 1))
    case ("move-column-to-workspace", 1):
      guard let index = Int(arguments[0]), index >= 1 else { return nil }
      return .layout(.moveToWorkspace(index - 1))
    case ("focus-workspace", 2), ("move-column-to-workspace", 2):
      guard let index = Int(arguments[0]), index >= 1,
        let workspace = focused.workspace(index - 1, onDisplayNamed: arguments[1])
      else { return nil }
      if name == "focus-workspace" { return .focusWorkspace(workspace) }
      return focused.window.map { .moveWindowToWorkspace($0, workspace, follow: true) }
    case ("set-column-width", 1): return size(.width, arguments[0], focused)
    case ("set-window-height", 1): return size(.height, arguments[0], focused)
    case ("resize", 1), ("resize", 2):
      // The edge the arrow points at: right and down grow, left and up shrink, 20 points unless
      // said
      let points = arguments.count == 2 ? arguments[1] : "20"
      guard !points.hasPrefix("+"), !points.hasPrefix("-") else { return nil }
      switch arguments[0] {
      case "left": return size(.width, "-" + points, focused)
      case "right": return size(.width, "+" + points, focused)
      case "up": return size(.height, "-" + points, focused)
      case "down": return size(.height, "+" + points, focused)
      default: return nil
      }
    case ("mode", 1): return .setMode(arguments[0])
    default: return nil
    }
  }

  /// Within the focused workspace while there is a column (left, right) or window (up, down) that
  /// way; up and down then go on through the workspaces, up as far as the top one and down as far
  /// as the last with windows; past those, to the display that way if there is one.
  private static func crossing(_ direction: Direction, moves: Bool, _ focused: Focused) -> Command {
    let within: LayoutCommand = moves ? .move(direction) : .focus(direction)
    guard let display = focused.display, let workspace = focused.workspace,
      focused.model.layout.display(toward: direction) != nil, !workspace.focusesFloating
    else { return .layout(within) }
    let column = focused.column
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
    guard atEdge else { return .layout(within) }
    return .layout(moves ? .moveToDisplay(direction) : .focusDisplay(direction))
  }

  private enum Dimension {
    case width, height
  }

  /// niri's `set-column-width` and `set-window-height` amounts: "50%" of the display or 800
  /// points; "+10%" or "-50" from the size the focused column or window is coming to. A share of
  /// a column given as a share stays a share. Nil with no tiled window focused.
  private static func size(_ dimension: Dimension, _ text: String, _ focused: Focused) -> Command? {
    let sign: Double? = text.hasPrefix("+") ? 1 : text.hasPrefix("-") ? -1 : nil
    let isShare = text.hasSuffix("%")
    let digits = text.dropFirst(sign == nil ? 0 : 1).dropLast(isShare ? 1 : 0)
    guard let amount = Double(digits), amount >= 0, let column = focused.column,
      let display = focused.display, let target = focused.target,
      !(focused.workspace?.focusesFloating ?? true)
    else { return nil }
    let area = display.spec.workArea.size
    let span = dimension == .width ? area.width : area.height
    let current = dimension == .width ? target.width : target.height
    let points: Double
    switch (sign, isShare) {
    case (nil, true):
      guard amount > 0, amount <= 100 else { return nil }
      if dimension == .width { return .layout(.setWidth(.proportion(amount / 100))) }
      points = span * amount / 100
    case (nil, false):
      guard amount > 0 else { return nil }
      points = amount
    case (let sign?, true):
      if dimension == .width, case .proportion(let share) = column.width {
        return .layout(.setWidth(.proportion(min(max(share + sign * amount / 100, 0.05), 1))))
      }
      points = current + sign * span * amount / 100
    case (let sign?, false):
      points = current + sign * amount
    }
    let size = max(points, 1)
    return .layout(dimension == .width ? .setWidth(.fixed(size)) : .setHeight(.fixed(size)))
  }
}

/// What is focused in a model, for the actions that depend on it
private struct Focused {
  let model: Model

  init(_ model: Model) {
    self.model = model
  }

  var display: Display? {
    let layout = model.layout
    return layout.displays.indices.contains(layout.focusedDisplay)
      ? layout.displays[layout.focusedDisplay] : nil
  }

  var workspace: Workspace? {
    display.map { $0.workspaces[$0.activeWorkspace] }
  }

  var column: Column? {
    guard let workspace, workspace.columns.indices.contains(workspace.activeColumn) else {
      return nil
    }
    return workspace.columns[workspace.activeColumn]
  }

  var window: WindowID? { model.layout.focusedWindow }

  /// Where the focused window comes to rest
  var target: CGRect? {
    guard let window else { return nil }
    return model.layout.placements(at: 0).first { $0.window == window }?.target
  }

  /// Workspace `index` (from the top) of the first display whose name has `name` in it
  func workspace(_ index: Int, onDisplayNamed name: String) -> WorkspaceID? {
    let display = model.layout.displays.first { $0.id.raw.localizedCaseInsensitiveContains(name) }
    guard let workspaces = display?.workspaces, workspaces.indices.contains(index) else {
      return nil
    }
    return workspaces[index].id
  }
}
