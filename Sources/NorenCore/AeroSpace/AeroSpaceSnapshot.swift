// AeroSpace as listed at one moment: every window (`list-windows --all`), every workspace
// (`list-workspaces --all`) and the focused window, as its focus-changed events tell it. What a
// part asked AeroSpace for one list at a time (the workspaces with windows, the visible ones, the
// focused one) is worked out from these two lists, so one reading serves every part.

/// AeroSpace's windows, workspaces and focused window, as listed at one moment.
public struct AeroSpaceSnapshot: Equatable, Sendable {
  public let windows: [ListedWindow]
  /// Every workspace, on a screen or not, in AeroSpace's order
  public let workspaces: [ListedWorkspace]
  /// AeroSpace's id of its focused window, nil when none is
  public let focusedId: UInt32?

  public init(windows: [ListedWindow], workspaces: [ListedWorkspace], focusedId: UInt32?) {
    self.windows = windows
    self.workspaces = workspaces
    self.focusedId = focusedId
  }

  /// The focused window, nil when none is or it is not listed (closed meanwhile)
  public var focused: ListedWindow? {
    focusedId.flatMap { id in windows.first { $0.id == id } }
  }

  /// The workspace with keyboard focus
  public var focusedWorkspace: ListedWorkspace? {
    workspaces.first(where: \.isFocused)
  }

  /// The names of the workspaces with at least one window, minimized or of a hidden app included,
  /// as AeroSpace's `list-workspaces --empty no` names them
  public var used: Set<String> {
    Set(windows.map(\.workspace))
  }

  /// The workspaces on a screen
  public var visible: [ListedWorkspace] {
    workspaces.filter(\.isVisible)
  }

  /// The windows on `workspace`, in AeroSpace's order
  public func windows(on workspace: String) -> [ListedWindow] {
    windows.filter { $0.workspace == workspace }
  }
}
