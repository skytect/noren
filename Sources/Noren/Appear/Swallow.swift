// The terminal windows swallowed (NorenCore/Swallowing), kept by the window that swallowed each:
// a terminal window waits on the hidden workspace, and comes back to the workspace it left, focused,
// once that window has closed. Kept in the user defaults, so a noren that restarts meanwhile still
// brings them back.
import CoreGraphics
import Foundation
import NorenCore
import os

final class Swallow {
  private static let key = "swallowed"

  private let aeroSpace: AeroSpaceClient
  private let log: Logger
  /// The swallowed terminal window and the workspace it left, by the window that swallowed it,
  /// window server ids all
  private var swallowed: [CGWindowID: (terminal: CGWindowID, workspace: String)] {
    didSet { save() }
  }

  init(aeroSpace: AeroSpaceClient, log: Logger) {
    self.aeroSpace = aeroSpace
    self.log = log
    let saved =
      UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Any]] ?? [:]
    swallowed = saved.reduce(into: [:]) { kept, entry in
      guard let window = CGWindowID(entry.key), let terminal = entry.value["terminal"] as? Int,
        let workspace = entry.value["workspace"] as? String
      else { return }
      kept[window] = (CGWindowID(terminal), workspace)
    }
  }

  /// Hides `terminal` while `window` (a window server id) takes its tile.
  func swallow(_ terminal: ListedWindow, by window: CGWindowID) async {
    guard let terminalId = terminal.nativeId else { return }
    do {
      _ = try await aeroSpace.run(
        ["move-node-to-workspace", "--window-id", String(terminal.id), Swallowing.workspace])
      swallowed[window] = (terminalId, terminal.workspace)
    } catch {
      log.error("could not swallow window \(terminal.id): \(error, privacy: .public)")
    }
  }

  /// Brings back each terminal window whose swallower has closed, all in one step.
  func release() async {
    let open = WindowFrames.existing(Array(swallowed.keys))
    let closed = swallowed.filter { !open.contains($0.key) }
    guard !closed.isEmpty else { return }
    let waiting: [ListedWindow]
    do {
      waiting = try await aeroSpace.snapshot().windows(on: Swallowing.workspace)
    } catch {
      log.error("could not list the swallowed windows: \(error, privacy: .public)")
      return
    }
    var commands: [[String]] = []
    for (_, entry) in closed {
      guard let terminal = waiting.first(where: { $0.nativeId == entry.terminal }) else { continue }
      commands.append(
        ["move-node-to-workspace", "--window-id", String(terminal.id), entry.workspace])
      commands.append(["focus", "--window-id", String(terminal.id)])
    }
    do {
      try await aeroSpace.run(all: commands)
      var updated = swallowed
      for (window, _) in closed { updated[window] = nil }
      swallowed = updated
    } catch {
      log.error("could not bring back the swallowed windows: \(error, privacy: .public)")
    }
  }

  private func save() {
    let saved = Dictionary(
      uniqueKeysWithValues: swallowed.map {
        (String($0.key), ["terminal": Int($0.value.terminal), "workspace": $0.value.workspace])
      })
    UserDefaults.standard.set(saved, forKey: Self.key)
  }
}
