import AppKit
import NorenCore
import os

/// noren running: its config read, the World (niri mode: noren places every window itself, no
/// AeroSpace) and its parts started.
///
/// A change to the config file that reads well starts noren afresh (the same process, exec'd
/// again), so no part needs a way to stop; one that does not read well is reported, and noren
/// carries on as it was until the file is fixed.
final class NorenApp {
  private let log = Logger(subsystem: "local.noren", category: "app")
  private var world: World?
  private var dock: DockLink?
  private var parts: [any Part] = []
  private var watcher: ConfigWatcher?
  /// The config file's text noren runs with, nil for no file
  private var configText: String?

  func run() -> Never {
    // Two engines would each place every window, against each other
    if let id = Bundle.main.bundleIdentifier,
      NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
        $0.processIdentifier != getpid()
      })
    {
      exit(Commands.fail("noren is already running"))
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    do {
      configText = try ConfigFile.text()
      start(try ConfigFile.config(configText))
    } catch {
      Problems.report("\(ConfigFile.url.path): \(error)")
    }
    do {
      watcher = try ConfigWatcher { [unowned self] in configChanged() }
    } catch {
      Problems.report("noren cannot follow changes to its config: \(error)")
    }
    NSApplication.shared.run()
    exit(0)
  }

  private func start(_ config: Config) {
    BundledAeroSpace.retire()
    let world = World(config: WorldConfig(config))
    self.world = world
    let dock = DockLink { [unowned world] event in world.handle(event) }
    world.commit = { [unowned dock] frame, applied in dock.send(frame, applied: applied) }
    self.dock = dock
    parts = makeParts(config: config, world: world)
    for part in parts { part.start() }
    world.followDisplays()
    log.info("started \(self.parts.count) parts")
    DistributedNotificationCenter.default().addObserver(
      forName: .init(Request.notification), object: nil, queue: .main
    ) { [unowned self, unowned world] notification in
      let words = (notification.object as? String)?.split(separator: " ").map(String.init) ?? []
      MainActor.assumeIsolated {
        if let command = Command(action: words, in: world.model) {
          world.send(command)
          return
        }
        guard let request = Request(arguments: words) else { return }
        if let command = Command(request, in: world.model) {
          world.send(command)
        }
        for part in parts { part.handle(request) }
      }
    }
  }

  private func configChanged() {
    let text: String?
    do {
      text = try ConfigFile.text()
    } catch {
      Problems.report("\(ConfigFile.url.path): \(error)")
      return
    }
    guard text != configText else { return }
    do {
      _ = try ConfigFile.config(text)
    } catch {
      Problems.report("\(ConfigFile.url.path): \(error); noren keeps running as it was")
      configText = text
      return
    }
    log.info("the config changed; starting afresh")
    guard let executable = Bundle.main.executablePath else { return }
    // The same process goes on, so the Dock would keep hiding windows the new start may never
    // find; it shows them all, and the new start hides what it places out of view
    dock?.stop()
    execv(executable, CommandLine.unsafeArgv)
    Problems.report(
      "noren could not start afresh with its new config: \(String(cString: strerror(errno)))")
  }
}
