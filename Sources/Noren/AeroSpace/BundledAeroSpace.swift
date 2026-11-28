// The AeroSpace inside Noren.app, which noren's AeroSpace build runs as a login agent of its own,
// local.noren.aerospace, registered through SMAppService. This build places windows itself, so at
// start it takes that agent back, which stops its AeroSpace: two window managers would fight over
// every window. Switching back to the AeroSpace build registers the agent again.
import ServiceManagement
import os

enum BundledAeroSpace {
  private static let log = Logger(subsystem: "local.noren", category: "aerospace")
  private static let agent = SMAppService.agent(plistName: "local.noren.aerospace.plist")

  /// Takes the agent back if it is registered, stopping the AeroSpace it runs.
  static func retire() {
    guard agent.status == .enabled || agent.status == .requiresApproval else { return }
    Task {
      do {
        try await agent.unregister()
        log.info("took back AeroSpace's agent: noren places the windows")
      } catch {
        Problems.report(
          "noren could not stop the AeroSpace it bundles (\(error)); quit it in System Settings > "
            + "General > Login Items, or two window managers fight over the windows")
      }
    }
  }
}
