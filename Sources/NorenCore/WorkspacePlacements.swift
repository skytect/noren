// Where each window was, kept so the windows go back after AeroSpace restarts: AeroSpace keeps its
// tree only while it runs, and a new process puts every window on the visible workspaces, laid out
// as an accordion when there are more than three (smartLayoutAtStartup in
// Sources/AppBundle/initAppBundle.swift), and shows each screen's first workspace. Windows are
// known by their window server id, which outlives an AeroSpace process and noren's too: the
// placements are saved with the snapshot. So is each workspace's tiling tree (TilingTree): a tiled
// window goes back with its workspace's tree, rebuilt in one command, in its place among the
// others, nested and sized as it was; the trees also bring the order back after the Mac restarts,
// once the windows opened afresh are matched to the recorded ones (Restore).
//
// A new AeroSpace finds windows only through Accessibility, and Accessibility shows none while the
// screen is locked (an update that lands at night): such a window is not listed when the others
// go back. It stays in the record, waiting, for as long as the window server still has it, and
// goes back to its workspace as soon as AeroSpace lists it.

/// The workspace and layout of each window AeroSpace listed, by window server id, and what was on
/// screen, under one AeroSpace process.
public struct WorkspacePlacements: Codable, Equatable, Sendable {
  /// Where a window was
  public struct Placement: Codable, Equatable, Sendable {
    public let window: UInt32
    public let workspace: String
    /// The layout of the window's container, as `aerospace layout` takes it
    public let layout: String
  }

  /// What was on screen
  public struct View: Codable, Equatable, Sendable {
    /// The workspace on each screen, the focused one last
    public let visible: [String]
    /// The focused window's window server id, nil when none was
    public let focused: UInt32?
  }

  /// The layouts `aerospace layout` sets; a window in any other (minimized, of a hidden app) is
  /// left in it
  private static let settable: Set = [
    "h_tiles", "v_tiles", "h_accordion", "v_accordion", "floating",
  ]

  /// The AeroSpace process the windows were listed under, or that they were put back under
  public var aeroSpace: Int32
  public let placements: [Placement]
  /// nil in placements saved before noren kept it
  public let view: View?
  /// The window server ids of recorded windows the new AeroSpace had not listed yet when the rest
  /// went back; nil when none wait (and in records saved before noren kept it)
  public var waiting: Set<UInt32>?
  /// Each workspace's tiling tree, by name, for the order, nesting and sizes of its tiled windows;
  /// nil in records saved before noren kept them
  public let trees: [String: TilingTree]?

  /// The placements of `windows` under the AeroSpace process `aeroSpace`, leaving out a window
  /// whose window server id AeroSpace lost, with the visible ones among `workspaces` and the
  /// `focused` window as the view, and the tiling trees of `workspaces` that hold a window.
  public init(
    _ windows: [ListedWindow], workspaces: [ListedWorkspace], focused: ListedWindow?,
    aeroSpace: Int32
  ) {
    self.aeroSpace = aeroSpace
    var seen = Set<UInt32>()
    placements = windows.compactMap { window in
      guard let id = window.nativeId, seen.insert(id).inserted else { return nil }
      return Placement(window: id, workspace: window.workspace, layout: window.layout)
    }
    let visible = workspaces.filter(\.isVisible)
    view = View(
      visible: visible.filter { !$0.isFocused }.map(\.name)
        + visible.filter(\.isFocused).map(\.name),
      focused: focused?.nativeId)
    var trees: [String: TilingTree] = [:]
    for workspace in workspaces {
      if let tree = workspace.tilingTree, !tree.windows.isEmpty { trees[workspace.name] = tree }
    }
    self.trees = trees
  }

  private init(
    aeroSpace: Int32, placements: [Placement], view: View?, waiting: Set<UInt32>?,
    trees: [String: TilingTree]?
  ) {
    self.aeroSpace = aeroSpace
    self.placements = placements
    self.view = view
    self.waiting = waiting
    self.trees = trees
  }

  /// The recorded windows `windows` does not list that the window server still has (`alive`):
  /// those to put back once AeroSpace finds them
  public func missing(from windows: [ListedWindow], alive: Set<UInt32>) -> Set<UInt32> {
    let listed = Set(windows.compactMap(\.nativeId))
    return Set(placements.map(\.window)).subtracting(listed).intersection(alive)
  }

  /// This record carried over to `fresh`, taken afresh under the same AeroSpace process: windows
  /// still waiting that `fresh` does not list and the window server still has (`alive`) keep
  /// their recorded placement and keep waiting, and so does the recorded tree of a workspace
  /// that holds one; every other window and workspace is as `fresh` has it.
  public func carried(into fresh: WorkspacePlacements, alive: Set<UInt32>) -> WorkspacePlacements {
    let listed = Set(fresh.placements.map(\.window))
    let still = (waiting ?? []).subtracting(listed).intersection(alive)
    var trees = fresh.trees ?? [:]
    for (workspace, tree) in self.trees ?? [:] where !still.isDisjoint(with: tree.windows) {
      trees[workspace] = tree
    }
    return WorkspacePlacements(
      aeroSpace: fresh.aeroSpace,
      placements: fresh.placements + placements.filter { still.contains($0.window) },
      view: fresh.view, waiting: still.isEmpty ? nil : still, trees: trees)
  }

  /// The aerospace commands that put the waiting windows `windows` lists back on their workspaces
  /// and in their layouts. What the screens show is left as it is: the person may be using them
  /// by the time a window turns up.
  public func putBackWaiting(_ windows: [ListedWindow]) -> [[String]] {
    guard let waiting, !waiting.isEmpty else { return [] }
    let found = windows.filter { $0.nativeId.map(waiting.contains) == true }
    let (moves, layouts, trees, _) = restoring(found, now: [:])
    return moves + layouts + trees
  }

  /// The commands that put `windows` back as recorded, and AeroSpace's id of each by its window
  /// server id: a window a recorded tree holds goes back with that tree, rebuilt unless the
  /// workspace has it already (`now`, the trees by workspace as they are); any other window is
  /// moved to its workspace and given its layout.
  private func restoring(_ windows: [ListedWindow], now: [String: TilingTree]) -> (
    moves: [[String]], layouts: [[String]], trees: [[String]], ids: [UInt32: UInt32]
  ) {
    let recorded = Dictionary(placements.map { ($0.window, $0) }, uniquingKeysWith: { a, _ in a })
    let recordedTrees = trees ?? [:]
    let tiled = Set(recordedTrees.values.flatMap(\.windows))
    var moves: [[String]] = []
    var layouts: [[String]] = []
    var inTrees = Set<UInt32>()
    var ids: [UInt32: UInt32] = [:]
    for window in windows {
      guard let nativeId = window.nativeId else { continue }
      ids[nativeId] = window.id
      if tiled.contains(nativeId) {
        inTrees.insert(nativeId)
        continue
      }
      guard let was = recorded[nativeId] else { continue }
      let id = String(window.id)
      if was.workspace != window.workspace {
        moves.append(["move-node-to-workspace", "--window-id", id, "--", was.workspace])
      }
      if was.layout != window.layout && Self.settable.contains(was.layout) {
        // Windows sharing a container all ask for its layout; after the first, quietly a no-op
        layouts.append(["layout", "--fail-if-noop", "--window-id", id, was.layout])
      }
    }
    let rebuilt = recordedTrees.keys.sorted().compactMap { workspace -> [String]? in
      guard let tree = recordedTrees[workspace], now[workspace] != tree,
        !inTrees.isDisjoint(with: tree.windows)
      else { return nil }
      return tree.restoring(workspace)
    }
    return (moves, layouts, rebuilt, ids)
  }

  /// The aerospace commands that put `windows` back as they were recorded, `workspaces` being
  /// AeroSpace's now: each untiled window not on its workspace moved there, then each not in its
  /// layout given it back (a window moved lands in its new workspace's root, so the layouts are
  /// set where the windows end up), then each workspace whose tiled windows are not as recorded
  /// given its recorded tree, its order, nesting and sizes, then each screen's workspace shown
  /// again and the window that was focused focused. A window not recorded, opened since, stays as
  /// it is.
  public func putBack(_ windows: [ListedWindow], workspaces: [ListedWorkspace]) -> [[String]] {
    var now: [String: TilingTree] = [:]
    for workspace in workspaces { now[workspace.name] = workspace.tilingTree }
    let (moves, layouts, trees, ids) = restoring(windows, now: now)
    guard let view else { return moves + layouts + trees }
    var shown: [[String]] = []
    var focused = workspaces.first(where: \.isFocused)?.name ?? ""
    for workspace in view.visible where workspace != focused {
      shown.append(["workspace", "--", workspace])
      focused = workspace
    }
    if let window = view.focused.flatMap({ ids[$0] }) {
      shown.append(["focus", "--window-id", String(window)])
    }
    return moves + layouts + trees + shown
  }

  /// The commands that give each workspace its recorded tree after the Mac or the session
  /// restarted, its windows opened afresh: `ids` maps each recorded window server id to the window
  /// taken for it, and a recorded window with none is left out of its tree.
  public func restoringTrees(renamed ids: [UInt32: UInt32]) -> [[String]] {
    let recordedTrees = trees ?? [:]
    return recordedTrees.keys.sorted().compactMap { workspace in
      recordedTrees[workspace]?.renamed(ids)?.restoring(workspace)
    }
  }
}
