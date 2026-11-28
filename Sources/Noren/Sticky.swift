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
  /// The latest request or event worked on; each waits for the one before
  private var working: Task<Void, Never>?

  init(config: StickyConfig, aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
    apps = Set(config.apps)
  }

  func handle(_ request: Request) {
    guard request == .togglePin else { return }
    next { [self] in await toggleFocused() }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .windowDetected(let window, _, let app?, _) where apps.contains(app):
      next { [self] in await pin(window) }
    case .focusedWorkspaceChanged(let workspace, _) where !pinned.isEmpty:
      next { [self] in await follow(to: workspace) }
    default:
      break
    }
  }

  private func next(_ work: @escaping () async -> Void) {
    working = Task { [previous = working] in
      await previous?.value
      await work()
    }
  }

  private func toggleFocused() async {
    do {
      guard
        let focused = try await aeroSpace.run(
          ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
          as: [ListedWindow].self
        ).first
      else { return }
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

  /// Brings the pinned windows to `workspace`; one that closed is no longer pinned
  private func follow(to workspace: String) async {
    for window in pinned {
      do {
        _ = try await aeroSpace.run([
          "move-node-to-workspace", "--window-id", String(window), "--", workspace,
        ])
      } catch {
        pinned.remove(window)
      }
    }
  }
}
