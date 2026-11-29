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
//
// Left out: the compositor's own, which macOS has no such thing for (quit, power, screenshots,
// spawning, the hotkey overlay, debug tints, screencasts, keyboard-shortcut inhibition, urgency,
// window rule opacity, windowed fullscreen); the `...-by-id` forms and `focus=false` and `scope`
// properties; and what noren's layout has no state for yet (maximize-to-edges, preset window
// heights, floating windows moved or focused by direction).
import CoreGraphics

extension Command {
  /// The command action `words` name for `model`, nil for none or for one that does not apply now
  /// (a resize with nothing focused): `["focus-workspace", "2"]` is `.layout(.focusWorkspace(1))`,
  /// workspaces counting from 1 as in niri.
  public init?(action words: [String], in model: Model) {
    guard let name = words.first else { return nil }
    let arguments = Array(words.dropFirst())
    let focused = Focused(model)
    let command: Command?
    if arguments.isEmpty, let plain = Self.plain[name] {
      command = plain
    } else if arguments.isEmpty, let action = Self.focused[name] {
      command = action(focused)
    } else {
      command = Self.withArguments(name, arguments, focused)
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
    "focus-column-first": .layout(.focusColumn(0)),
    "focus-column-last": .layout(.focusColumn(.max)),
    "focus-window-top": .layout(.focusTile(0)),
    "focus-window-bottom": .layout(.focusTile(.max)),
    "focus-window-or-workspace-down": .layout(.focus(.down)),
    "focus-window-or-workspace-up": .layout(.focus(.up)),
    "focus-workspace-previous": .layout(.focusPreviousWorkspace),
    "move-column-left": .layout(.move(.left)),
    "move-column-right": .layout(.move(.right)),
    "move-window-down-or-to-workspace-down": .layout(.move(.down)),
    "move-window-up-or-to-workspace-up": .layout(.move(.up)),
    "move-column-to-new-workspace-below": .layout(.moveToNewWorkspace(below: true, .column)),
    "move-column-to-new-workspace-above": .layout(.moveToNewWorkspace(below: false, .column)),
    "move-window-to-new-workspace-below": .layout(.moveToNewWorkspace(below: true, .window)),
    "move-window-to-new-workspace-above": .layout(.moveToNewWorkspace(below: false, .window)),
    "move-workspace-up": .layout(.moveWorkspace(by: -1)),
    "move-workspace-down": .layout(.moveWorkspace(by: 1)),
    "consume-or-expel-window-left": .layout(.consumeOrExpel(.left)),
    "consume-or-expel-window-right": .layout(.consumeOrExpel(.right)),
    "consume-window-into-column": .layout(.consumeIntoColumn),
    "expel-window-from-column": .layout(.expelFromColumn),
    "swap-window-left": .layout(.swapWindow(.left)),
    "swap-window-right": .layout(.swapWindow(.right)),
    // A window's width is its column's (niri scrolling.rs:2713-2735)
    "switch-preset-column-width": .layout(.cycleWidth(forward: true)),
    "switch-preset-column-width-back": .layout(.cycleWidth(forward: false)),
    "switch-preset-window-width": .layout(.cycleWidth(forward: true)),
    "switch-preset-window-width-back": .layout(.cycleWidth(forward: false)),
    "maximize-column": .layout(.setWidth(.proportion(1))),
    "expand-column-to-available-width": .layout(.expandColumnToAvailableWidth),
    "reset-window-height": .layout(.resetHeight),
    "fullscreen-window": .layout(.toggleFullscreen),
    "center-column": .layout(.centreColumn),
    // Only the active column can be centred (niri scrolling.rs:2262-2282)
    "center-window": .layout(.centreColumn),
    "center-visible-columns": .layout(.centreVisibleColumns),
    "toggle-column-tabbed-display": .layout(.toggleTabbed),
    "unset-workspace-name": .layout(.nameWorkspace(nil)),
    "toggle-window-floating": .toggleFloating(nil),
    "toggle-overview": .toggleOverview,
    "close-window": .closeWindow(nil),
    "focus-window-previous": .focusPreviousWindow(sameApp: false),
    // The recent windows switcher's binds (niri's `recent-windows { binds {} }`)
    "next-window": .switcher(.step(forward: true, sameApp: false)),
    "previous-window": .switcher(.step(forward: false, sameApp: false)),
  ]

  /// The actions that take no argument and depend on what is focused
  private static let focused: [String: @Sendable (Focused) -> Command?] = {
    var actions: [String: @Sendable (Focused) -> Command?] = [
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
      "focus-workspace-up": { step(forward: false, carrying: nil, $0.model) },
      "focus-workspace-down": { step(forward: true, carrying: nil, $0.model) },
      "move-column-to-workspace-up": { step(forward: false, carrying: .column, $0.model) },
      "move-column-to-workspace-down": { step(forward: true, carrying: .column, $0.model) },
      "move-window-to-workspace-up": { step(forward: false, carrying: .window, $0.model) },
      "move-window-to-workspace-down": { step(forward: true, carrying: .window, $0.model) },
      "move-column-to-first": { focused in
        focused.workspace.map { .layout(.moveColumn(by: -$0.activeColumn)) }
      },
      "move-column-to-last": { focused in
        focused.workspace.map { .layout(.moveColumn(by: $0.columns.count - 1 - $0.activeColumn)) }
      },
      // Within the column only (niri scrolling.rs:1626-1700, 1793-1807)
      "focus-window-down": { tile(1, $0).map { .layout(.focusTile($0)) } },
      "focus-window-up": { tile(-1, $0).map { .layout(.focusTile($0)) } },
      "move-window-down": { tile(1, $0).map { _ in .layout(.move(.down)) } },
      "move-window-up": { tile(-1, $0).map { _ in .layout(.move(.up)) } },
      "focus-window-down-or-column-left": { tile(1, $0, else: .focus(.left)) },
      "focus-window-down-or-column-right": { tile(1, $0, else: .focus(.right)) },
      "focus-window-up-or-column-left": { tile(-1, $0, else: .focus(.left)) },
      "focus-window-up-or-column-right": { tile(-1, $0, else: .focus(.right)) },
      "focus-window-down-or-top": { tile(1, $0, else: .focusTile(0)) },
      "focus-window-up-or-bottom": { tile(-1, $0, else: .focusTile(.max)) },
      // niri scrolling.rs focus_right or focus_column_first, focus_left or focus_column_last
      "focus-column-right-or-first": { focused in
        guard let workspace = focused.workspace else { return nil }
        let atLast = workspace.activeColumn >= workspace.columns.count - 1
        return .layout(atLast ? .focusColumn(0) : .focus(.right))
      },
      "focus-column-left-or-last": { focused in
        guard let workspace = focused.workspace else { return nil }
        return .layout(workspace.activeColumn == 0 ? .focusColumn(.max) : .focus(.left))
      },
      // niri input/mod.rs: the window that way in the column, else the monitor that way
      "focus-window-or-monitor-up": { orDisplay(-1, toward: .up, $0) },
      "focus-window-or-monitor-down": { orDisplay(1, toward: .down, $0) },
      "switch-focus-between-floating-and-tiling": { focused in
        focused.workspace?.focusesFloating == true ? focusTiling(focused) : focusFloating(focused)
      },
      "focus-floating": { focusFloating($0) },
      "focus-tiling": { focusTiling($0) },
      "move-window-to-floating": { focused in
        guard let window = focused.window, focused.workspace?.focusesFloating == false else {
          return nil
        }
        return .setFloating(window, true)
      },
      "move-window-to-tiling": { focused in
        guard let window = focused.window, focused.workspace?.focusesFloating == true else {
          return nil
        }
        return .setFloating(window, false)
      },
      "set-window-fullscreen": { focused in
        focused.tiledColumn?.isFullscreen == false ? .layout(.toggleFullscreen) : nil
      },
      "unset-window-fullscreen": { focused in
        focused.tiledColumn?.isFullscreen == true ? .layout(.toggleFullscreen) : nil
      },
      "open-overview": { $0.model.overviewShown ? nil : .toggleOverview },
      "close-overview": { $0.model.overviewShown ? .toggleOverview : nil },
    ]
    // niri's monitor actions, a direction or the next or previous in order, each as the same
    // action given that word (`focus-monitor-left` is `focus-monitor left`)
    for verb in monitorVerbs {
      for target in ["left", "right", "up", "down", "next", "previous"] {
        actions["\(verb)-\(target)"] = { monitor(verb, target, $0) }
      }
    }
    return actions
  }()

  private static let monitorVerbs = [
    "focus-monitor", "move-window-to-monitor", "move-column-to-monitor",
    "move-workspace-to-monitor",
  ]

  private static let takingArguments = Set([
    "focus-workspace", "move-column-to-workspace", "move-window-to-workspace", "set-column-width",
    "set-window-width", "set-window-height", "resize", "mode", "focus-window", "focus-column",
    "focus-window-in-column", "move-column-to-index", "move-workspace-to-index",
    "set-column-display", "set-workspace-name", "focus-window-previous", "next-window",
    "previous-window",
  ]).union(monitorVerbs)

  private static func withArguments(_ name: String, _ arguments: [String], _ focused: Focused)
    -> Command?
  {
    // niri's `filter="app-id"` property: only the focused window's app
    if arguments == ["filter=app-id"] {
      switch name {
      case "focus-window-previous": return .focusPreviousWindow(sameApp: true)
      case "next-window": return .switcher(.step(forward: true, sameApp: true))
      case "previous-window": return .switcher(.step(forward: false, sameApp: true))
      default: return nil
      }
    }
    if monitorVerbs.contains(name) {
      guard arguments.count == 1 else { return nil }
      return monitor(name, arguments[0], focused)
    }
    let number = arguments.first.flatMap { Int($0) }.flatMap { $0 >= 1 ? $0 - 1 : nil }
    switch (name, arguments.count) {
    // niri's `focus-window --id`: the window by its id, as `noren windows` lists it
    case ("focus-window", 1):
      guard let id = UInt32(arguments[0]) else { return nil }
      return .focusWindow(id)
    case ("focus-workspace", 1):
      if let number { return .layout(.focusWorkspace(number)) }
      return focused.named(arguments[0]).map { _ in .layout(.focusNamedWorkspace(arguments[0])) }
    case ("move-column-to-workspace", 1), ("move-window-to-workspace", 1):
      let carried: Carried = name == "move-column-to-workspace" ? .column : .window
      if let number {
        return .layout(
          .moveTo(display: focused.model.layout.focusedDisplay, workspace: number, carried))
      }
      return focused.named(arguments[0]).map {
        .layout(.moveTo(display: $0.display, workspace: $0.workspace, carried))
      }
    case ("focus-workspace", 2), ("move-column-to-workspace", 2), ("move-window-to-workspace", 2):
      guard let number, let display = focused.display(named: arguments[1]),
        focused.model.layout.displays[display].workspaces.indices.contains(number)
      else { return nil }
      if name == "focus-workspace" {
        return .focusWorkspace(focused.model.layout.displays[display].workspaces[number].id)
      }
      let carried: Carried = name == "move-column-to-workspace" ? .column : .window
      return .layout(.moveTo(display: display, workspace: number, carried))
    case ("focus-column", 1): return number.map { .layout(.focusColumn($0)) }
    case ("focus-window-in-column", 1): return number.map { .layout(.focusTile($0)) }
    case ("move-column-to-index", 1):
      // niri `move_column_to_index` (scrolling.rs:1702-1708): past the last is the last
      guard let number, let workspace = focused.workspace, !workspace.columns.isEmpty else {
        return nil
      }
      return .layout(
        .moveColumn(by: min(number, workspace.columns.count - 1) - workspace.activeColumn))
    case ("move-workspace-to-index", 1):
      // niri `move_workspace_to_idx` (monitor.rs:1309-1360)
      guard let number, let display = focused.display else { return nil }
      return .layout(
        .moveWorkspace(by: min(number, display.workspaces.count - 1) - display.activeWorkspace))
    case ("set-column-display", 1):
      guard let column = focused.tiledColumn, ["normal", "tabbed"].contains(arguments[0]) else {
        return nil
      }
      return column.isTabbed == (arguments[0] == "tabbed") ? nil : .layout(.toggleTabbed)
    case ("set-workspace-name", 1): return .layout(.nameWorkspace(arguments[0]))
    case ("set-column-width", 1), ("set-window-width", 1):
      return size(.width, arguments[0], focused)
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
  /// as the last with windows; past those, to the display that way if there is one, carrying the
  /// column left and right and the window up and down.
  private static func crossing(_ direction: Direction, moves: Bool, _ focused: Focused) -> Command {
    let within: LayoutCommand = moves ? .move(direction) : .focus(direction)
    guard let display = focused.display, let workspace = focused.workspace,
      let target = focused.model.layout.display(toward: direction), !workspace.focusesFloating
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
    guard moves else { return .layout(.focusDisplay(target)) }
    let carried: Carried = direction == .left || direction == .right ? .column : .window
    return .layout(.moveTo(display: target, workspace: nil, carried))
  }

  /// The workspace above (back) or below (forward) on the focused display: shown, or with the
  /// focused window or column carried there; nil past either end.
  static func step(forward: Bool, carrying: Carried?, _ model: Model) -> Command? {
    let layout = model.layout
    guard layout.displays.indices.contains(layout.focusedDisplay) else { return nil }
    let display = layout.displays[layout.focusedDisplay]
    let index = display.activeWorkspace + (forward ? 1 : -1)
    guard display.workspaces.indices.contains(index) else { return nil }
    guard let carrying else { return .layout(.focusWorkspace(index)) }
    return .layout(.moveTo(display: layout.focusedDisplay, workspace: index, carrying))
  }

  /// The index of the window `step` places from the focused one in its column, if there is one
  private static func tile(_ step: Int, _ focused: Focused) -> Int? {
    guard let column = focused.tiledColumn else { return nil }
    let index = column.activeTile + step
    return column.tiles.indices.contains(index) ? index : nil
  }

  /// The window `step` places away in the focused column, or else `fallback`
  private static func tile(_ step: Int, _ focused: Focused, else fallback: LayoutCommand)
    -> Command
  {
    .layout(tile(step, focused).map { .focusTile($0) } ?? fallback)
  }

  /// The window `step` places away in the focused column, or else the display `direction`
  private static func orDisplay(_ step: Int, toward direction: Direction, _ focused: Focused)
    -> Command?
  {
    if let index = tile(step, focused) { return .layout(.focusTile(index)) }
    return focused.model.layout.display(toward: direction).map { .layout(.focusDisplay($0)) }
  }

  private static func focusFloating(_ focused: Focused) -> Command? {
    guard focused.workspace?.focusesFloating == false else { return nil }
    return (focused.workspace?.floating.last?.window).map { .layout(.activate($0)) }
  }

  private static func focusTiling(_ focused: Focused) -> Command? {
    guard focused.workspace?.focusesFloating == true else { return nil }
    return (focused.column?.activeWindow).map { .layout(.activate($0)) }
  }

  /// One of niri's monitor actions, `verb`, toward the display `target` names: a direction, next
  /// or previous in order (wrapping), or a name
  private static func monitor(_ verb: String, _ target: String, _ focused: Focused) -> Command? {
    let layout = focused.model.layout
    guard !layout.displays.isEmpty else { return nil }
    let count = layout.displays.count
    let index: Int?
    switch target {
    case "left": index = layout.display(toward: .left)
    case "right": index = layout.display(toward: .right)
    case "up": index = layout.display(toward: .up)
    case "down": index = layout.display(toward: .down)
    case "next": index = (layout.focusedDisplay + 1) % count
    case "previous": index = (layout.focusedDisplay + count - 1) % count
    default: index = focused.display(named: target)
    }
    guard let index else { return nil }
    switch verb {
    case "focus-monitor": return .layout(.focusDisplay(index))
    case "move-window-to-monitor": return .layout(.moveTo(display: index, workspace: nil, .window))
    case "move-column-to-monitor": return .layout(.moveTo(display: index, workspace: nil, .column))
    default: return .layout(.moveWorkspaceToDisplay(index))
    }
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
    guard let amount = Double(digits), amount >= 0, let column = focused.tiledColumn,
      let display = focused.display, let target = focused.target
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

  /// The focused column, unless a floating window has focus
  var tiledColumn: Column? {
    workspace?.focusesFloating == false ? column : nil
  }

  var window: WindowID? { model.layout.focusedWindow }

  /// Where the focused window comes to rest
  var target: CGRect? {
    guard let window else { return nil }
    return model.layout.placements(at: 0).first { $0.window == window }?.target
  }

  /// The first display whose name has `name` in it, any case
  func display(named name: String) -> Int? {
    model.layout.displays.firstIndex { $0.id.raw.localizedCaseInsensitiveContains(name) }
  }

  /// The workspace named `name`, on any display
  func named(_ name: String) -> (display: Int, workspace: Int)? {
    for (d, display) in model.layout.displays.enumerated() {
      if let w = display.workspaces.firstIndex(where: { $0.name == name }) { return (d, w) }
    }
    return nil
  }
}
