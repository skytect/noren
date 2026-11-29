// One display's workspaces, stacked vertically, after niri's `Monitor` (niri 0e0d706c
// src/layout/monitor.rs). Workspaces are dynamic: there is always exactly one empty workspace at
// the bottom, a workspace that empties is removed once focus leaves it, and the few named in the
// config stay even when empty (monitor.rs:664-693).

import CoreGraphics

/// A stable id for a display, kept across reconnects (its name and serial).
public struct DisplayID: Hashable, Sendable, Codable, CustomStringConvertible {
  public let raw: String
  public init(_ raw: String) { self.raw = raw }
  public var description: String { raw }
}

/// What the layout is told about a connected display.
public struct DisplaySpec: Equatable, Sendable, Codable {
  public let id: DisplayID
  /// The display's frame in the window server's global coordinates (y down).
  public let frame: CGRect
  /// The part of `frame` windows may use: less the bar and any reserved edge.
  public let workArea: CGRect
  /// The width a new column opens at on this display.
  public let newColumnWidth: ColumnWidth
  /// Workspaces named in the config for this display, top first; they stay when empty.
  public let namedWorkspaces: [String]

  public init(
    id: DisplayID, frame: CGRect, workArea: CGRect, newColumnWidth: ColumnWidth = .proportion(0.5),
    namedWorkspaces: [String] = []
  ) {
    self.id = id
    self.frame = frame
    self.workArea = workArea
    self.newColumnWidth = newColumnWidth
    self.namedWorkspaces = namedWorkspaces
  }
}

/// Which workspace the display shows, as a fractional index while switching (niri
/// `WorkspaceSwitch`, monitor.rs:150-180).
enum WorkspaceSwitch: Equatable, Sendable {
  case still
  case moving(Spring)
  case tracking(WorkspaceGesture)
}

/// A workspace swipe in progress (niri `WorkspaceSwitchGesture`, monitor.rs:160-180).
struct WorkspaceGesture: Equatable, Sendable {
  var tracker = SwipeTracker()
  /// The workspace focused when the swipe began; the swipe reaches one either side of it.
  var centre: Int
  var start: Double
  var current: Double
}

/// A display and its workspaces. It saves at rest: no switch under way.
public struct Display: Equatable, Sendable, Codable {
  /// Touchpad travel that switches one workspace (niri `WORKSPACE_GESTURE_MOVEMENT`,
  /// monitor.rs:37).
  public static let workspaceGestureTravel = 300.0

  public internal(set) var spec: DisplaySpec
  public internal(set) var workspaces: [Workspace]
  public internal(set) var activeWorkspace = 0
  var switching = WorkspaceSwitch.still
  /// The workspace shown before the one shown now (niri `previous_workspace_id`, monitor.rs:70-71)
  var previousWorkspace: WorkspaceID?

  private enum CodingKeys: String, CodingKey {
    case spec, workspaces, activeWorkspace, previousWorkspace
  }

  public var id: DisplayID { spec.id }

  init(spec: DisplaySpec, workspaces: [Workspace]) {
    self.spec = spec
    self.workspaces = workspaces
  }

  func area(gaps: Double) -> LayoutArea {
    LayoutArea(
      view: spec.frame.size,
      work: spec.workArea.offsetBy(dx: -spec.frame.minX, dy: -spec.frame.minY), gaps: gaps)
  }

  /// The gap between stacked workspaces: a tenth of the display's height (niri `workspace_gap`,
  /// monitor.rs:1377-1381).
  public var workspaceStride: Double { spec.frame.height * 1.1 }

  /// The workspace index shown at the top of the display at `time`, fractional mid-switch.
  public func renderIndex(at time: Double) -> Double {
    switch switching {
    case .still: Double(activeWorkspace)
    case .moving(let spring): spring.value(at: time)
    case .tracking(let gesture): gesture.current
    }
  }

  func index(of workspace: WorkspaceID) -> Int? { workspaces.firstIndex { $0.id == workspace } }

  // MARK: Switching (niri monitor.rs:457-507, 988-1014)

  /// Shows workspace `index`, gliding from wherever the display is now at its current speed.
  mutating func activateWorkspace(_ index: Int, now: Double, options: LayoutOptions) {
    let index = min(max(index, 0), workspaces.count - 1)
    guard index != activeWorkspace else { return }
    let velocity: Double
    if case .moving(let spring) = switching {
      velocity = spring.velocity(at: now)
    } else {
      velocity = 0
    }
    let from = renderIndex(at: now)
    previousWorkspace = workspaces[activeWorkspace].id
    activeWorkspace = index
    switching = .moving(
      Spring(
        from: from, to: Double(index), velocity: velocity, at: now,
        parameters: options.workspaceMotion, precision: 0.001))
  }

  /// Puts `workspace` in the stack at `index`, the shown one and a switch under way staying where
  /// they are on screen (niri `add_workspace_at`, monitor.rs:415-436).
  mutating func insert(_ workspace: Workspace, at index: Int) {
    workspaces.insert(workspace, at: index)
    guard index <= activeWorkspace else { return }
    activeWorkspace += 1
    switch switching {
    case .still: break
    case .moving(var spring):
      spring.shift(by: 1)
      switching = .moving(spring)
    case .tracking(var gesture):
      gesture.centre += 1
      gesture.start += 1
      gesture.current += 1
      switching = .tracking(gesture)
    }
  }

  /// Moves the shown workspace `step` places up or down the stack, still shown. A trailing empty
  /// workspace it leaves or takes is put back after the change (Layout.changing).
  mutating func moveActiveWorkspace(by step: Int) {
    let target = activeWorkspace + step
    guard step != 0, workspaces.indices.contains(target) else { return }
    workspaces.insert(workspaces.remove(at: activeWorkspace), at: target)
    activeWorkspace = target
    switching = .still
  }

  // MARK: The workspace swipe (niri monitor.rs:1864-2106)

  mutating func beginWorkspaceGesture(now: Double) {
    let current = renderIndex(at: now)
    switching = .tracking(
      WorkspaceGesture(centre: activeWorkspace, start: current, current: current))
  }

  private func gestureBounds(_ gesture: WorkspaceGesture) -> (lower: Double, upper: Double) {
    (Double(max(gesture.centre - 1, 0)), Double(min(gesture.centre + 1, workspaces.count - 1)))
  }

  /// Follows the fingers: `delta` in touchpad travel, positive moving down the stack.
  mutating func trackWorkspaces(delta: Double, at time: Double) {
    guard case .tracking(var gesture) = switching else { return }
    gesture.tracker.push(delta, at: time)
    let bounds = gestureBounds(gesture)
    gesture.current = RubberBand.workspaces.clamp(
      gesture.start + gesture.tracker.position / Self.workspaceGestureTravel, lower: bounds.lower,
      upper: bounds.upper)
    switching = .tracking(gesture)
  }

  /// Lets go: the stack springs to the workspace nearest where it would have coasted, with the
  /// fingers' speed, damped by the band when past an end.
  mutating func endWorkspaceGesture(now: Double, options: LayoutOptions) {
    guard case .tracking(var gesture) = switching else { return }
    gesture.tracker.push(0, at: now)
    let bounds = gestureBounds(gesture)
    let position = gesture.tracker.position / Self.workspaceGestureTravel
    let projected = gesture.tracker.projectedEnd / Self.workspaceGestureTravel
    let landing = Int(min(max(gesture.start + projected, bounds.lower), bounds.upper).rounded())
    let velocity =
      gesture.tracker.velocity / Self.workspaceGestureTravel
      * RubberBand.workspaces.clampDerivative(
        gesture.start + position, lower: bounds.lower, upper: bounds.upper)
    if landing != activeWorkspace { previousWorkspace = workspaces[activeWorkspace].id }
    activeWorkspace = landing
    switching = .moving(
      Spring(
        from: gesture.current, to: Double(landing), velocity: velocity, at: now,
        parameters: options.workspaceMotion, precision: 0.001))
  }

  // MARK: Dynamic workspaces

  /// Whether the bottom workspace is something other than an empty, unnamed one, so a new one
  /// must go below it. Appending is safe at any time: no index shifts.
  var needsTrailingEmpty: Bool {
    guard let last = workspaces.last else { return true }
    return !last.isEmpty || last.name != nil
  }

  /// Removes empty, unnamed workspaces other than the focused one and the bottom one (niri
  /// `clean_up_workspaces`, monitor.rs:664-693). Like niri, only when no switch is under way, as
  /// removing one shifts what the switch is between.
  mutating func removeEmptyWorkspaces() {
    guard switching == .still else { return }
    for index in stride(from: workspaces.count - 2, through: 0, by: -1)
    where index != activeWorkspace && workspaces[index].isEmpty && workspaces[index].name == nil {
      workspaces.remove(at: index)
      if activeWorkspace > index { activeWorkspace -= 1 }
    }
  }

  func isSettled(at time: Double) -> Bool {
    switch switching {
    case .still: break
    case .moving(let spring): if !spring.isSettled(at: time) { return false }
    case .tracking: return false
    }
    return workspaces.allSatisfy { $0.isSettled(at: time) }
  }

  mutating func settle(at time: Double) {
    if case .moving(let spring) = switching, spring.isSettled(at: time) { switching = .still }
    for index in workspaces.indices { workspaces[index].settle(at: time) }
  }
}
