// Pinned windows, floating over every workspace: `noren pin` pins the focused window or unpins it,
// and the windows of the apps [sticky] apps names are pinned as they open (picture in picture, a
// call). When another workspace gains focus, the pinned windows move to it, floating as they were.
import NorenCore
import os

final class Sticky: Part {
  private let log = Logger(subsystem: "local.noren", category: "sticky")
  private let aeroSpace: AeroSpaceClient
  private let apps: Set<String>
  /// WindowServer CGWindowIDs of the pinned windows (stable across AeroSpace restarts)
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
      work.enqueue { [self] in await pin(aeroSpaceId: window) }
    case .focusedWorkspaceChanged(let workspace, _):
      work.enqueue { [self] in await follow(to: workspace) }
    default:
      break
    }
  }

  private func toggleFocused() async {
    do {
      guard let focused = try await aeroSpace.snapshot().focused, let native = focused.nativeId
      else { return }
      if pinned.remove(native) != nil {
        log.info("unpinned window \(focused.id) (native \(native))")
      } else {
        await pin(aeroSpaceId: focused.id, nativeId: native)
      }
    } catch {
      log.error("could not pin the focused window: \(error, privacy: .public)")
    }
  }

  private func pin(aeroSpaceId: UInt32, nativeId: UInt32? = nil) async {
    do {
      let native: UInt32
      if let nativeId {
        native = nativeId
      } else if let found = try await aeroSpace.snapshot().windows.first(where: {
        $0.id == aeroSpaceId
      })?.nativeId {
        native = found
      } else {
        return
      }
      _ = try await aeroSpace.run(["layout", "--window-id", String(aeroSpaceId), "floating"])
      pinned.insert(native)
    } catch {
      log.error("could not float window \(aeroSpaceId) to pin it: \(error, privacy: .public)")
    }
  }

  /// Brings the pinned windows to `workspace`, all in one step; one that closed is no longer
  /// pinned
  private func follow(to workspace: String) async {
    guard !pinned.isEmpty else { return }
    do {
      let windows = try await aeroSpace.snapshot().windows
      let byNative = Dictionary(
        windows.compactMap { w in w.nativeId.map { ($0, w.id) } },
        uniquingKeysWith: { first, _ in first })
      pinned.formIntersection(byNative.keys)
      let ids = pinned.compactMap { byNative[$0] }.sorted()
      guard !ids.isEmpty else { return }
      try await aeroSpace.run(
        all: ids.map {
          ["move-node-to-workspace", "--window-id", String($0), "--", workspace]
        })
    } catch {
      log.error("could not bring the pinned windows along: \(error, privacy: .public)")
    }
  }
}
