// The one-shot commands, run as `noren COMMAND [ARGS]` instead of the app. None but `windows`
// needs a privacy permission, so any copy of noren runs them.
//
//   noren sidecar               disconnects if an iPad is connected, otherwise connects the first
//                               one nearby as a second screen (Sidecar)
//   noren sidecar list          the iPads Sidecar can use, marking connected ones
//   noren lock                  locks the screen at once, as Lock Screen in the Apple menu does
//   noren lock check            only looks the lock function up (exit 0 when it is there)
//   noren displays-off          puts every display to sleep, once hands are off the keys
//   noren displays-off check    only checks that pmset is there
//   noren display-mode          lists the sizes the built-in screen offers ("Looks like" in
//                               Displays settings), marking the current one
//   noren display-mode W H      changes to that size, in points (the sharpest mode of that size,
//                               at the highest refresh rate), and keeps it across restarts
//   noren special [send]        shows or hides the special workspace over the focused one; with
//                               send, puts the focused window in it or takes it back out
//   noren pin                   pins the focused window to every workspace, or unpins it
//   noren hints                 a letter on each window on screen: typing one focuses its window
//   noren overview              every workspace with windows: clicking one or typing its name goes
//                               there
//   noren workspace next|prev [move]  the next or previous workspace with windows on the focused
//                               screen; with move, the focused window goes along
//   noren keys                  the key bindings, as a cheat sheet: noren.toml's [keys]
//   noren windows               the displays and the windows noren places, with whether each
//                               tiles or floats; needs the Accessibility permission
//   noren mode NAME             changes the key bindings to those of mode NAME in [keys]
//   noren ACTION [ARGS]         one of niri's actions, by its name, as [keys] binds them:
//                               focus-column-left, move-column-to-workspace 2, ...
//   noren close                 closes the focused window; an app in [close] quit-apps quits
//                               instead when that was its last window
//   noren expect APP-ID         the app's next window is the person's, however long it takes to
//                               open: a key that asks an app for a window runs this first
//   noren wallpaper make OUT.heic HH:MM=IMAGE...  a dynamic wallpaper, each image shown from its
//                               time until the next
import Foundation
import NorenCore

enum Commands {
  static let usage = """
    usage: noren                                    (the app)
           noren sidecar [list]
           noren lock [check]
           noren displays-off [check]
           noren display-mode [WIDTH HEIGHT]
           noren special [send]
           noren pin
           noren hints
           noren overview
           noren workspace next|prev [move]
           noren keys
           noren windows
           noren mode NAME
           noren ACTION [ARGS]
           noren close
           noren expect APP-ID
           noren wallpaper make OUT.heic HH:MM=IMAGE...
    """

  /// The commands run in their own process, by name
  private static let commands: [String: @MainActor ([String]) -> Int32] = [
    "sidecar": Sidecar.run, "lock": Lock.run, "displays-off": DisplaysOff.run,
    "display-mode": DisplayModeCommand.run, "keys": Keys.run, "windows": WindowsCommand.run,
    "wallpaper": WallpaperCommand.run,
  ]

  /// Runs the command `name` with `arguments`, and returns its exit status.
  static func run(_ name: String, _ arguments: [String]) -> Int32 {
    if let command = commands[name] { return command(arguments) }
    return post([name] + arguments)
  }

  /// Whether `name` is a command that runs in its own process rather than a request to the app
  static func runsAlone(_ name: String) -> Bool {
    commands[name] != nil
  }

  /// Hands the command or request `words` make to the running app
  private static func post(_ words: [String]) -> Int32 {
    guard words.first.map(Command.isAction) == true || Request(arguments: words) != nil else {
      return fail(usage, status: 2)
    }
    DistributedNotificationCenter.default().postNotificationName(
      .init(Request.notification), object: words.joined(separator: " "), userInfo: nil,
      deliverImmediately: true)
    return 0
  }

  /// Prints `message` on stderr and returns `status`.
  static func fail(_ message: String, status: Int32 = 1) -> Int32 {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    return status
  }
}
