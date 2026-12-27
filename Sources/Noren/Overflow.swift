// A tiled container whose windows cannot all fit, their apps keeping them at least so wide or so
// tall, becomes an accordion, AeroSpace's own (`layout accordion`, which keeps its orientation),
// and goes back to tiles once they fit (NorenCore/TileFit decides which). AeroSpace says when the
// tiles on a visible workspace change, or an app keeps a window larger than asked
// (layout-changed, nix/aerospace/tile-sizes.patch); the windows are listed then, and each
// container needing it is changed with one command. The sizes are the apps' own, read back by
// AeroSpace as it sets them, so nothing waits for windows to settle.
//
// Nothing is changed while a mouse button is down: a window being dragged, or the gap between
// tiles (GapResize), is left to the person until they let go. A resize that goes past an app's
// least size (Resize, GapResize) leaves the other windows room, so it does not count as a
// container that cannot fit.
//
// A command that finds the container already as asked (`--fail-if-noop`: the person changed it
// meanwhile) is not counted as noren's doing, so an accordion the person made is never set back.
// Which accordions are noren's is kept in the defaults, so noren starting again still knows.
import AppKit
import NorenCore
import os

final class Overflow: Part {
  private let log = Logger(subsystem: "local.noren", category: "overflow")
  private let aeroSpace: AeroSpaceClient
  private var fit: TileFit
  /// What `fit` last kept in the defaults
  private var saved: TileFit.Kept?
  private static let keptKey = "overflow.kept"
  /// The look under way, nil when none is
  private var looking: Task<Void, Never>?
  /// Whether AeroSpace said something changed while a look was under way
  private var again = false

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
    let kept = UserDefaults.standard.data(forKey: Self.keptKey).flatMap {
      try? JSONDecoder().decode(TileFit.Kept.self, from: $0)
    }
    fit = kept.map(TileFit.init(kept:)) ?? TileFit()
    saved = kept
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .connected:
      fit.reconnected()
      if let gaps = aeroSpace.configFacts?.innerGaps {
        fit.gaps = [.width: gaps.horizontal, .height: gaps.vertical]
      }
    case .layoutChanged:
      break
    default:
      return
    }
    look()
  }

  /// Looks at the containers, and again once done if AeroSpace said more changed meanwhile
  private func look() {
    guard looking == nil else {
      again = true
      return
    }
    looking = Task {
      repeat {
        again = false
        await change()
      } while again
      looking = nil
    }
  }

  /// Changes the layout of each container that needs it
  private func change() async {
    if NSEvent.pressedMouseButtons != 0
      || CGEventSource.buttonState(.hidSystemState, button: .left)
    {
      // Retry shortly after mouse release so layout changes during Drag/GapResize are not dropped
      Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(150))
        self?.look()
      }
      return
    }
    let windows: [ListedWindow]
    do {
      windows = try await aeroSpace.snapshot().windows
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      return
    }
    for change in fit.changes(for: windows) {
      let (layout, window) =
        switch change {
        case .accordion(let window): ("accordion", window)
        case .tiles(let window): ("tiles", window)
        }
      do {
        _ = try await aeroSpace.run(
          ["layout", "--window-id", String(window), "--fail-if-noop", layout])
        fit.applied(change)
        log.notice("window \(window)'s container made \(layout, privacy: .public)")
        log.notice(
          "its workspace's windows: \(self.sizes(onWorkspaceOf: window, among: windows), privacy: .public)"
        )
      } catch {
        log.error(
          "could not make window \(window)'s container \(layout, privacy: .public): \(error, privacy: .public)"
        )
      }
    }
    save()
  }

  /// Each window on `window`'s workspace with its tile's size and the least size its app keeps,
  /// for the log
  private func sizes(onWorkspaceOf window: UInt32, among windows: [ListedWindow]) -> String {
    let workspace = windows.first { $0.id == window }?.workspace
    return windows.filter { $0.workspace == workspace }.map { listed in
      let tile = listed.treePath.last.map { "\(Int($0.rect.width))x\(Int($0.rect.height))" }
      let least = listed.nativeId.map { "\(fit.least(of: $0))" }
      return "\(listed.id) \(listed.appName) \(tile ?? "?") least \(least ?? "?")"
    }.joined(separator: ", ")
  }

  private func save() {
    let kept = fit.kept
    guard kept != saved, let data = try? JSONEncoder().encode(kept) else { return }
    UserDefaults.standard.set(data, forKey: Self.keptKey)
    saved = kept
  }
}
