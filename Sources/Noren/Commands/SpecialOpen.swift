// `noren special open [--app APP] PATH...`: opens the paths, with APP (a bundle id or an app's
// path) or else the first path's default app, and has the running noren show the window they open
// in in the special workspace, put there before it is ever seen tiled (Special.swift). The request
// goes out before the app is asked, so it is there for the app's first window.
import AppKit
import NorenCore

enum SpecialOpen {
  static let usage = "usage: noren special open [--app BUNDLE-ID|APP-PATH] PATH..."

  static func run(_ arguments: [String]) -> Int32 {
    var paths = arguments
    var named: String?
    if paths.first == "--app" {
      guard paths.count >= 2 else { return Commands.fail(usage, status: 2) }
      named = paths[1]
      paths.removeFirst(2)
    }
    guard !paths.isEmpty else { return Commands.fail(usage, status: 2) }
    let cwd = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
    let urls = paths.map { URL(filePath: $0, relativeTo: cwd).standardizedFileURL }
    if let missing = urls.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
      return Commands.fail("special open: no such file: \(missing.path)")
    }
    guard let app = application(named, opening: urls[0]) else {
      return Commands.fail(
        "special open: no app \(named.map { "named \($0)" } ?? "opens \(urls[0].path)")")
    }
    guard let id = Bundle(url: app)?.bundleIdentifier else {
      return Commands.fail("special open: \(app.path) has no bundle id")
    }
    guard Commands.post(["special", "expect", id]) == 0 else { return 1 }
    let opened = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var failure: Error?
    NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init()) {
      @Sendable _, error in
      failure = error
      opened.signal()
    }
    opened.wait()
    if let failure { return Commands.fail("special open: \(failure.localizedDescription)") }
    return 0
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
