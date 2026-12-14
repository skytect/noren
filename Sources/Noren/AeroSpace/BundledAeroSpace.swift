// The AeroSpace inside Noren.app (Contents/Helpers/AeroSpace.app, built by nix/aerospace). It runs
// as a login agent of its own, local.noren.aerospace (Contents/Library/LaunchAgents), which noren
// registers through SMAppService and nothing else loads: a second owner of the label is a job
// neither can take back (launchd refuses the withdrawal, error 144). Being its own agent,
// AeroSpace keeps running, and the windows stay where they are, while noren starts afresh or
// updates alone.
//
// At start, another AeroSpace running (installed by hand or by Homebrew) is quit, and said so: two
// would fight over every window. Then the agent is registered and loaded if it is not, and if the
// AeroSpace running is another build than the one beside noren's `aerospace` command (noren was
// updated), it is restarted onto it.
import AppKit
import NorenCore
import ServiceManagement
import os

final class BundledAeroSpace: Part {
  nonisolated static let label = "local.noren.aerospace"
  private nonisolated static let bundleId = "bobko.aerospace"

  private let log = Logger(subsystem: "local.noren", category: "aerospace")
  /// The bundled app and command
  private let app: URL
  private let command: URL

  /// nil when noren runs without the bundled AeroSpace (`swift run`): then AeroSpace is the user's
  init?() {
    let contents = Bundle.main.bundleURL.appending(path: "Contents")
    app = contents.appending(path: "Helpers/AeroSpace.app").resolvingSymlinksInPath()
    command = contents.appending(path: "MacOS/aerospace")
    guard FileManager.default.fileExists(atPath: app.path) else { return nil }
  }

  func start() {
    quitOthers()
    Task {
      await register()
      await restartIfOtherBuild()
    }
  }

  /// Quits every AeroSpace running that is not the bundled one
  private func quitOthers() {
    for running in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleId) {
      guard let url = running.bundleURL?.resolvingSymlinksInPath(), url != app else { continue }
      running.terminate()
      Problems.report(
        "quit the AeroSpace at \(url.path): noren runs its own. If it comes back, take it out of "
          + "System Settings > General > Login Items")
    }
  }

  /// Registers the agent if it is not; registered yet not loaded (another owner of the label went
  /// away, and macOS loads registered agents only at login), registers it afresh, which loads it
  private func register() async {
    let service = SMAppService.agent(plistName: "\(Self.label).plist")
    let target = "gui/\(getuid())/\(Self.label)"
    if service.status == .enabled, await Self.run("/bin/launchctl", ["print", target])?.status != 0
    {
      do {
        try await service.unregister()
      } catch {
        log.error("could not take back AeroSpace's unloaded agent: \(error, privacy: .public)")
      }
    }
    if service.status != .enabled {
      do {
        try service.register()
      } catch {
        log.error("could not register AeroSpace's agent: \(error, privacy: .public)")
      }
    }
    switch service.status {
    case .enabled:
      log.info("AeroSpace runs as \(Self.label, privacy: .public)")
    case .requiresApproval:
      Problems.report(
        "AeroSpace waits to be allowed: turn Noren on in System Settings > General > Login Items")
    default:
      Problems.report("AeroSpace could not be started (its agent is \(service.status))")
    }
  }

  private nonisolated static let lastWatchdogRestart = OSAllocatedUnfairLock<
    ContinuousClock.Instant?
  >(initialState: nil)
  private nonisolated static let watchdogLog = Logger(
    subsystem: "local.noren", category: "aerospace")

  /// Restarts the bundled AeroSpace agent if it is alive yet stopped answering IPC, rate-limited so
  /// concurrent timed-out requests only trigger one kickstart.
  @concurrent
  nonisolated static func restartIfWedged() async {
    let app = Bundle.main.bundleURL.appending(path: "Contents/Helpers/AeroSpace.app")
    guard FileManager.default.fileExists(atPath: app.path) else { return }
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty else {
      return
    }
    let shouldRestart = lastWatchdogRestart.withLock { last -> Bool in
      let now = ContinuousClock.now
      if let last, now - last < .seconds(15) { return false }
      last = now
      return true
    }
    guard shouldRestart else { return }
    let target = "gui/\(getuid())/\(label)"
    watchdogLog.error("AeroSpace stopped answering IPC; restarting \(target, privacy: .public)")
    _ = await run("/bin/launchctl", ["kickstart", "-k", target], timeout: .seconds(5))
  }

  /// Restarts the agent's AeroSpace if it is another build than the bundled one
  private func restartIfOtherBuild() async {
    // Its exit status is not looked at: with no AeroSpace answering, it fails yet names its own
    guard let (_, output) = await Self.run(command.path, ["-v"], timeout: .seconds(5)),
      let versions = AeroSpaceVersions(output: output), versions.appIsOtherBuild
    else { return }
    log.info(
      "AeroSpace \(versions.app ?? "", privacy: .public) runs; restarting it onto \(versions.command, privacy: .public)"
    )
    let target = "gui/\(getuid())/\(Self.label)"
    let result = await Self.run("/bin/launchctl", ["kickstart", "-k", target], timeout: .seconds(5))
    if result?.status != 0 {
      Problems.report(
        "could not restart AeroSpace onto noren's build (\(target)): \(result?.output ?? "")")
    }
  }

  /// `executable`'s exit status and output, nil when it could not run or exceeded `timeout`. Off
  /// the main thread: AeroSpace may be slow to answer.
  @concurrent
  private nonisolated static func run(
    _ executable: String, _ arguments: [String], timeout: Duration? = nil
  ) async -> (
    status: Int32, output: String
  )? {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
      try process.run()
    } catch {
      return nil
    }
    var timer: DispatchWorkItem?
    let timedOut = OSAllocatedUnfairLock(initialState: false)
    if let timeout {
      let item = DispatchWorkItem {
        timedOut.withLock { $0 = true }
        if process.isRunning { process.terminate() }
      }
      let comps = timeout.components
      let nanos = comps.seconds * 1_000_000_000 + comps.attoseconds / 1_000_000_000
      DispatchQueue.global(qos: .utility).asyncAfter(
        deadline: .now() + .nanoseconds(Int(nanos)), execute: item)
      timer = item
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    timer?.cancel()
    if timedOut.withLock({ $0 }) { return nil }
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
  }
}
