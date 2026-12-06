// `noren special open [--app APP] TARGET...`: opens the files or web links (OpenRequest), with APP
// (a bundle id or an app's path), else the [links] browser for a web link, else the first target's
// default app, and has the running noren show the window they open in in the special workspace,
// put there before it is ever seen tiled (Special.swift). The request goes out before the app is
// asked, so it is there for the app's first window.
import AppKit
import NorenCore

enum SpecialOpen {
  static let usage = "usage: noren special open [--app BUNDLE-ID|APP-PATH] PATH|URL..."

  static func run(_ arguments: [String]) -> Int32 {
    var targets = arguments
    var named: String?
    if targets.first == "--app" {
      guard targets.count >= 2 else { return Commands.fail(usage, status: 2) }
      named = targets[1]
      targets.removeFirst(2)
    }
    guard !targets.isEmpty else { return Commands.fail(usage, status: 2) }
    let cwd = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
    let request = OpenRequest(
      targets, app: named, linksBrowser: linksBrowser(), directory: cwd)
    if let missing = request.missing.first {
      return Commands.fail("special open: no such file: \(missing.path)")
    }
    let first = request.urls[0]
    guard let app = application(request.app, opening: first) else {
      return Commands.fail(
        "special open: no app \(request.app.map { "named \($0)" } ?? "opens \(first.absoluteString)")"
      )
    }
    guard let id = Bundle(url: app)?.bundleIdentifier else {
      return Commands.fail("special open: \(app.path) has no bundle id")
    }
    guard Commands.post(["special", "expect", id]) == 0 else { return 1 }
    let opened = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var failure: Error?
    NSWorkspace.shared.open(request.urls, withApplicationAt: app, configuration: .init()) {
      @Sendable _, error in
      failure = error
      opened.signal()
    }
    opened.wait()
    if let failure { return Commands.fail("special open: \(failure.localizedDescription)") }
    return 0
  }

  /// The browser [links] names, nil when it names none or the config cannot be read (a web link
  /// then goes to the default app)
  private static func linksBrowser() -> String? {
    (try? ConfigFile.config(ConfigFile.text()))?.links.browser
  }

  /// The app `named` names (a bundle id or a path), or else the one that opens `url` by default
  private static func application(_ named: String?, opening url: URL) -> URL? {
    guard let named else { return NSWorkspace.shared.urlForApplication(toOpen: url) }
    if named.contains("/") {
      return URL(filePath: named, directoryHint: .isDirectory)
    }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: named)
  }
}
