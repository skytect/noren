// Focus rules: commands run as focus moves into and out of matching windows (Config's
// focus-rule), followed through each revision of the World's model. For example, a remote
// desktop's session windows can put noren's keys in a mode that passes every key through, and the
// keyboard remapper in a layer without its own shortcuts. A command that runs noren with one of
// its actions (`noren mode passthrough`, `noren focus-workspace 2`) is sent to the World at once,
// in order with focus; any other is run as a program.
//
// When noren starts, what was run before is unknown, so every rule runs its commands for where
// focus is: enter inside it, leave outside. Leave commands are written to be harmless when
// nothing was entered.
import Foundation
import NorenCore
import os

final class FocusRules: Part {
  private let log = Logger(subsystem: "local.noren", category: "focus-rules")
  private let world: World
  private var tracker: FocusRuleTracker
  /// The focused window last followed, as the rules see it; nil before the first revision
  private var focused: FocusedWindow??
  /// The latest commands run; each run waits for the one before, so they run in the order focus
  /// moved
  private var following: Task<Void, Never>?

  init(rules: [FocusRule], world: World) {
    self.world = world
    tracker = FocusRuleTracker(rules: rules)
  }

  func start() {
    world.onRevision { [unowned self] model in follow(model) }
  }

  private func follow(_ model: Model) {
    let window = model.focusedWindow.flatMap { model.windows[$0] }.map {
      FocusedWindow(appId: $0.bundleID, title: $0.title)
    }
    guard focused != .some(window) else { return }
    let commands = focused == nil ? tracker.reset(window) : tracker.focus(window)
    focused = .some(window)
    following = Task { [previous = following] in
      await previous?.value
      for command in commands { await run(command) }
    }
  }

  /// Runs `command`: noren's own action goes to the World, anything else runs as a program,
  /// looked up on PATH unless it is a path.
  private func run(_ command: [String]) async {
    let shown = command.joined(separator: " ")
    if URL(fileURLWithPath: command[0]).lastPathComponent == "noren",
      let action = Command(action: Array(command.dropFirst()), in: world.model)
    {
      world.send(action)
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
