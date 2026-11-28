// `noren close`: closes the focused window through AeroSpace, as its `close` does. An app the
// config's `[close] quit-apps` names quits instead when that was its last window
// (`close --quit-if-last-window`), for apps that keep running with no windows, or that refuse a
// plain close of their one window. noren's stay part counts a key bound to `noren close` as a close.
import Foundation
import NorenCore

enum Close {
  static func run(_ arguments: [String]) -> Int32 {
    guard arguments.isEmpty else { return Commands.fail("usage: noren close", status: 2) }
    var config = CloseConfig()
    var status: Int32 = 0
    do {
      config = try ConfigFile.config(ConfigFile.text()).close
    } catch {
      // The window still closes, as a plain close
      status = Commands.fail("close: cannot read \(ConfigFile.url.path): \(error)")
    }
    // Asked only when some app may quit, so a plain close costs one AeroSpace call
    let app =
      config.quitApps.isEmpty
      ? nil
      : AeroSpaceCommand.output(["list-windows", "--focused", "--format", "%{app-bundle-id}"])
    guard AeroSpaceCommand.output(config.command(app: app)) != nil else {
      return Commands.fail("close: AeroSpace did not close the focused window")
    }
    return status
  }
}
