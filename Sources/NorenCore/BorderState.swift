// Pure state machine for Border's visibility and glide-settle lifecycle: keeps monitor/workspace
// switch pairing, corner-parked window retries, and glide settle waits in one unit-tested place.

/// Tracks whether the focus border should hide, wait for a window/glide, or show.
public struct BorderState: Equatable, Sendable {
  /// What `Border` should do after evaluating the current target window.
  public enum Action: Equatable, Sendable {
    /// Hide the ring window completely (no target, fullscreen, or held window).
    case hide
    /// Keep the ring cleared while waiting for a corner-parked window to move onto screen;
    /// `retryAfter` is nil once retries are exhausted.
    case waitForWindow(retryAfter: Double?)
    /// Keep the ring cleared until a workspace pan or tile glide settles.
    case waitForGlide(retryAfter: Double)
    /// Show the ring over the target window (`cancelLeave` restores opacity without fading).
    case show(cancelLeave: Bool)
  }

  /// How long a monitor/workspace event pair stays valid to recognize a cross-monitor switch.
  public static let pairWindow: Double = 0.25
  /// Retry interval and cap when waiting for a slow app to move out of a screen corner.
  public static let cornerRetryDelay: Double = 0.02
  public static let maxCornerRetries = 75

  private struct SwitchEvent: Equatable, Sendable {
    let workspace: String
    let at: Double
  }

  private var monitorSwitch: SwitchEvent?
  private var workspaceSwitch: SwitchEvent?
  private var away = false
  private var glideUntil: Double = -.infinity
  private var cornerRetries = 0
  private var cancelledLeave = false

  public init() {}

  /// Whether the ring is currently cleared out of the way of motion.
  public var isAway: Bool { away }

  /// Resets per-target retry state when focus moves to a different window.
  public mutating func retargetChanged() {
    cornerRetries = 0
  }

  /// Records AeroSpace's `focused-monitor-changed` event. Returns true if it cancelled a pending
  /// workspace-pan leave for the same switch.
  @discardableResult
  public mutating func focusedMonitorChanged(workspace: String, now: Double) -> Bool {
    if let ws = workspaceSwitch, ws.workspace == workspace, now - ws.at < Self.pairWindow {
      workspaceSwitch = nil
      cancelGlide()
      return true
    }
    monitorSwitch = SwitchEvent(workspace: workspace, at: now)
    return false
  }

  /// Records AeroSpace's `focused-workspace-changed` event. Returns true if the ring should leave
  /// for a same-monitor workspace pan.
  @discardableResult
  public mutating func focusedWorkspaceChanged(
    workspace: String, glides: Bool, settle: Double, now: Double
  ) -> Bool {
    if let ms = monitorSwitch, ms.workspace == workspace, now - ms.at < Self.pairWindow {
      monitorSwitch = nil
      cancelGlide()
      return false
    }
    guard glides else { return false }
    workspaceSwitch = SwitchEvent(workspace: workspace, at: now)
    away = true
    cancelledLeave = false
    glideUntil = now + settle
    return true
  }

  /// Evaluates the current target window and returns the action `Border` should perform.
  public mutating func evaluate(
    hasTarget: Bool, onScreen: Bool, moved: Bool, byPointer: Bool, glides: Bool, settle: Double,
    now: Double
  ) -> Action {
    guard hasTarget else {
      cancelGlide()
      cancelledLeave = false
      cornerRetries = 0
      return .hide
    }
    guard onScreen else {
      away = true
      cancelledLeave = false
      if cornerRetries < Self.maxCornerRetries {
        cornerRetries += 1
        return .waitForWindow(retryAfter: Self.cornerRetryDelay)
      }
      return .waitForWindow(retryAfter: nil)
    }
    cornerRetries = 0
    if !away, moved, !byPointer, glides {
      away = true
      cancelledLeave = false
      glideUntil = now + settle
    }
    if away, !byPointer, now < glideUntil {
      return .waitForGlide(retryAfter: glideUntil - now)
    }
    let instant = cancelledLeave
    away = false
    cancelledLeave = false
    return .show(cancelLeave: instant)
  }

  private mutating func cancelGlide() {
    if away { cancelledLeave = true }
    away = false
    glideUntil = -.infinity
  }
}
