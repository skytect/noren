// The one-shot commands, run as `noren COMMAND [ARGS]` instead of the app. None needs a privacy
// permission, so any copy of noren runs them.
//
//   noren sidecar               disconnects if an iPad is connected, otherwise connects the first
//                               one nearby as a second screen (Sidecar)
//   noren sidecar list          the iPads Sidecar can use, marking connected ones
//   noren mic [mute|unmute]     mutes every microphone in the device itself, so every app records
//                               silence, or unmutes them; with no argument, flips them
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
//   noren special open [--app APP] PATH|URL...  opens the files or web links (with APP, a bundle
//                               id or an app's path, else the [links] browser for a link, else the
//                               default app) straight in the special workspace
//   noren pin                   pins the focused window to every workspace, or unpins it
//   noren hints                 a letter on each window on screen: typing one focuses its window
//   noren overview              every workspace with windows: clicking one or typing its name goes
//                               there
//   noren workspace next|prev [move]  the next or previous workspace with windows on the focused
//                               screen; with move, the focused window goes along
//   noren expect APP-ID         says the app (a bundle id) was just asked for a new window: its
//                               next window stays on the workspace in use and takes focus, as one
//                               opened by a key, however long the app takes (a key binding runs it
//                               before asking the app)
//   noren resize ARROW [POINTS]  moves the edge between the focused window and its neighbour the
//                               way ARROW (left, right, up, down) points, by POINTS (20)
//   noren keys                  the running AeroSpace's bindings, as a cheat sheet
//   noren close                 closes the focused window; an app in [close] quit-apps quits
//                               instead when that was its last window
//   noren wallpaper make OUT.heic HH:MM=IMAGE...  a dynamic wallpaper, each image shown from its
//                               time until the next
//   noren notes                 shows the notes panel with the note last open, or hides it
//   noren notes new|scratch     the panel with a new note, or the scratch note (emptied on hide)
//   noren notes open ID         the panel with the note ID
//   noren notes list [--json]   every note's id and title (as JSON: id, title, preview, modified)
import Foundation
import NorenCore

enum Commands {
  static let usage = """
    usage: noren                                    (the app)
           noren sidecar [list]
           noren mic [mute|unmute]
           noren lock [check]
           noren displays-off [check]
           noren display-mode [WIDTH HEIGHT]
           noren resize left|right|up|down [POINTS]
           noren special [send]
           noren special open [--app BUNDLE-ID|APP-PATH] PATH|URL...
           noren pin
           noren hints
           noren overview
           noren workspace next|prev [move]
           noren expect APP-ID
           noren keys
           noren close
           noren wallpaper make OUT.heic HH:MM=IMAGE...
           noren notes [new|scratch|open ID|list [--json]]
           noren curtain [--ready PATH] [--timeout SECONDS]
    """

  /// Runs the command `name` with `arguments`, and returns its exit status.
  static func run(_ name: String, _ arguments: [String]) async -> Int32 {
    switch name {
    case "sidecar": Sidecar.run(arguments)
    case "mic": Mic.run(arguments)
    case "lock": Lock.run(arguments)
    case "displays-off": DisplaysOff.run(arguments)
    case "display-mode": DisplayModeCommand.run(arguments)
    case "resize": await Resize.run(arguments)
    case "keys": await Keys.run(arguments)
    case "close": await Close.run(arguments)
    case "wallpaper": WallpaperCommand.run(arguments)
    case "notes": NotesCommand.run(arguments)
    case "curtain": await Curtain.run(arguments)
    case "special" where arguments.first == "open": SpecialOpen.run(Array(arguments.dropFirst()))
    case "special", "pin", "hints", "overview", "workspace", "expect": post([name] + arguments)
    default: fail(usage, status: 2)
    }
  }

  /// Hands the request `words` make to the running app
  static func post(_ words: [String]) -> Int32 {
    guard Request(arguments: words) != nil else { return fail(usage, status: 2) }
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
