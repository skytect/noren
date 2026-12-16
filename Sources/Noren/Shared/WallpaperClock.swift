// The one timer for wallpapers that change with the time of day, and the word that the wallpaper
// may have changed. Displays shows each frame's still as it comes due (WallpaperStills); each bar
// paints the wallpaper behind it. Each asks for a tick at its schedule's next change, the earliest
// asked is the timer's, and every observer is told at each tick, when noren sets a wallpaper, and
// when the screens, the clock or the time zone change or the Mac wakes: a timer follows none of
// those. Told, an observer looks at the wallpaper afresh and asks for its next tick again.
import AppKit

enum WallpaperClock {
  private static var observers: [(URL?) -> Void] = []
  private static var timer: Timer?
  private static var due: Date?

  /// Calls `observer` whenever the wallpaper may have changed or a frame asked for comes due.
  static func observe(_ observer: @escaping (URL?) -> Void) {
    if observers.isEmpty { followSystem() }
    observers.append(observer)
  }

  /// Asks for a tick at `date`, the next change of a wallpaper shown.
  static func tick(at date: Date) {
    if let due, due <= date { return }
    timer?.invalidate()
    let timer = Timer(fire: date, interval: 0, repeats: false) { _ in
      MainActor.assumeIsolated { changed() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    due = date
  }

  /// Tells every observer the wallpaper may have changed; `url` is the picture noren just set,
  /// since `NSWorkspace.desktopImageURL(for:)` can still return the previous one synchronously.
  static func changed(to url: URL? = nil) {
    timer?.invalidate()
    timer = nil
    due = nil
    for observer in observers { observer(url) }
  }

  private static func followSystem() {
    let center = NotificationCenter.default
    for name in [
      NSApplication.didChangeScreenParametersNotification, .NSSystemClockDidChange,
      .NSSystemTimeZoneDidChange,
    ] {
      _ = center.addObserver(forName: name, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated {
          NSTimeZone.resetSystemTimeZone()
          changed()
        }
      }
    }
    _ = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { changed() }
    }
  }
}
