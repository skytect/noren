// Pinned windows, floating over every workspace: `noren pin` pins the focused window or unpins it,
// and the windows of the apps [sticky] apps names are pinned as they open (picture in picture, a
// call). When another workspace gains focus, the pinned windows move to it, floating as they were.
import NorenCore
import os

final class Sticky: Part {
  private let log = Logger(subsystem: "local.noren", category: "sticky")
  private let aeroSpace: AeroSpaceClient
  private let apps: Set<String>
  /// AeroSpace's ids of the pinned windows
  private var pinned: Set<UInt32> = []
  /// The requests and events worked on, one at a time
  private let work = SerialQueue()

  init(config: StickyConfig, aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
    apps = Set(config.apps)
  }

  func handle(_ request: Request) {
    guard request == .togglePin else { return }
    work.enqueue { [self] in await toggleFocused() }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .windowDetected(let window, _, let app?, _) where apps.contains(app):
      work.enqueue { [self] in await pin(window) }
    case .focusedWorkspaceChanged(let workspace, _) where !pinned.isEmpty:
      work.enqueue { [self] in await follow(to: workspace) }
    default:
      break
    }
  }

  private func toggleFocused() async {
    do {
      guard let focused = try await aeroSpace.snapshot().focused else { return }
      if pinned.remove(focused.id) != nil {
        log.info("unpinned window \(focused.id)")
      } else {
        await pin(focused.id)
      }
    } catch {
      log.error("could not pin the focused window: \(error, privacy: .public)")
    }
  }

  private func pin(_ window: UInt32) async {
    do {
      _ = try await aeroSpace.run(["layout", "--window-id", String(window), "floating"])
      pinned.insert(window)
    } catch {
      log.error("could not float window \(window) to pin it: \(error, privacy: .public)")
    }
  }

  /// Brings the pinned windows to `workspace`, all in one step; one that closed is no longer
  /// pinned
  private func follow(to workspace: String) async {
    do {
      let open = Set(try await aeroSpace.snapshot().windows.map(\.id))
      pinned.formIntersection(open)
      try await aeroSpace.run(
        all: pinned.sorted().map {
          ["move-node-to-workspace", "--window-id", String($0), "--", workspace]
        })
    } catch {
      log.error("could not bring the pinned windows along: \(error, privacy: .public)")
    }
  }
}
