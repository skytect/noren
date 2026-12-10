// Focus rules: commands run as focus moves into and out of matching windows (Config's
// focus-rule). For example, a remote desktop's session windows can put AeroSpace in a mode that
// passes every key through, and the keyboard remapper in a layer without its own shortcuts.
//
// When noren starts or AeroSpace comes back, what was run before is unknown, so every rule runs
// its commands for where focus is: enter inside it, leave outside. Leave commands are written to
// be harmless when nothing was entered.
import Foundation
import NorenCore
import os

final class FocusRules: Part {
  private let log = Logger(subsystem: "local.noren", category: "focus-rules")
  private let aeroSpace: AeroSpaceClient
  private var tracker: FocusRuleTracker
  /// The focus changes being followed, so commands run in the order focus moved
  private let changes = SerialQueue()

  init(rules: [FocusRule], aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
    tracker = FocusRuleTracker(rules: rules)
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .connected: follow(reset: true)
    case .focusChanged: follow(reset: false)
    default: break
    }
  }

  private func follow(reset: Bool) {
    changes.enqueue { [self] in
      let window: FocusedWindow?
      do {
        // A title is read only for the rules that look at it: the app may be slow to give it
        let title = tracker.readsTitles ? try await aeroSpace.focusedTitle() : ""
        window = try await aeroSpace.snapshot().focused.map {
          FocusedWindow(appId: $0.bundleId, title: title)
        }
      } catch {
        log.error("could not read the focused window: \(error, privacy: .public)")
        return
      }
      for command in reset ? tracker.reset(window) : tracker.focus(window) {
        await run(command)
      }
    }
  }

  /// Runs `command`: through AeroSpace's socket when it is an aerospace command, else as a
  /// program, looked up on PATH unless it is a path.
  private func run(_ command: [String]) async {
    let shown = command.joined(separator: " ")
    if command[0] == "aerospace" {
      do {
        _ = try await aeroSpace.run(Array(command.dropFirst()))
      } catch {
        log.error("\(shown, privacy: .public): \(error, privacy: .public)")
      }
      return
    }
    let process = Process()
    if command[0].contains("/") {
      process.executableURL = URL(fileURLWithPath: command[0])
      process.arguments = Array(command.dropFirst())
    } else {
      process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      process.arguments = command
    }
    process.standardInput = FileHandle.nullDevice
    let status: Int32 = await withCheckedContinuation { continuation in
      process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
      do {
        try process.run()
      } catch {
        process.terminationHandler = nil
        log.error("\(shown, privacy: .public): \(error, privacy: .public)")
        continuation.resume(returning: -1)
      }
    }
    if status > 0 { log.error("\(shown, privacy: .public) exited with \(status)") }
  }
}
