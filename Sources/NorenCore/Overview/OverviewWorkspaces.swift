// Which workspaces the overview (Noren/Overview) shows, and which one typed keys go to. It shows
// every workspace with windows, on every screen, in AeroSpace's order, but the ones noren keeps
// out of sight. A workspace is gone to by typing its name: once the keys typed so far are one
// workspace's whole name and begin no other's, at once; when they also begin another's (1 among 1
// and 12), after a moment, or at once with Return.

/// The workspaces in the overview, with their windows.
public struct OverviewWorkspaces: Equatable, Sendable {
  /// One workspace in the overview.
  public struct Workspace: Equatable, Sendable {
    public let name: String
    public let isFocused: Bool
    /// Its windows, in AeroSpace's order
    public let windows: [ListedWindow]

    public init(name: String, isFocused: Bool, windows: [ListedWindow]) {
      self.name = name
      self.isFocused = isFocused
      self.windows = windows
    }
  }

  /// Where the keys typed so far lead.
  public enum Match: Equatable, Sendable {
    /// To this workspace alone: go there now
    case only(String)
    /// To this workspace, but they also begin a longer name: go there unless another key follows
    case unlessMore(String)
    /// Only to longer names: wait for the next key
    case more
    /// Nowhere
    case none
  }

  public let workspaces: [Workspace]

  public init(workspaces: [Workspace]) {
    self.workspaces = workspaces
  }

  /// The overview of `listed` (every screen's workspaces) with `windows` (every window).
  public init(listed: [ListedWorkspace], windows: [ListedWindow]) {
    let byWorkspace = Dictionary(grouping: windows, by: \.workspace)
    self.init(
      workspaces: listed.compactMap { workspace in
        guard !HiddenWorkspaces.names.contains(workspace.name),
          let windows = byWorkspace[workspace.name]
        else { return nil }
        return Workspace(name: workspace.name, isFocused: workspace.isFocused, windows: windows)
      })
  }

  /// Where `typed` leads.
  public func match(_ typed: String) -> Match {
    guard !typed.isEmpty else { return .none }
    let names = workspaces.map(\.name)
    let longer = names.contains { $0.count > typed.count && $0.hasPrefix(typed) }
    switch (names.contains(typed), longer) {
    case (true, false): return .only(typed)
    case (true, true): return .unlessMore(typed)
    case (false, true): return .more
    case (false, false): return .none
    }
  }
}
