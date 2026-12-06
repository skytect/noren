// What `noren special open` is asked to open, and with which app. A web link (http or https) goes as
// it is; anything else is a file path, against the working directory. The Mac's browser is noren
// itself when [links] names a browser, so a web link with no app named goes to that browser, not
// to the default app, whose window would never come.
import Foundation

public struct OpenRequest: Equatable, Sendable {
  /// What to open, in the order given
  public let urls: [URL]
  /// The app to open them with (a bundle id or an app's path), nil for the first one's default app
  public let app: String?

  public init(_ targets: [String], app: String?, linksBrowser: String?, directory: URL) {
    urls = targets.map { target in
      if let url = URL(string: target), Self.isWeb(url) { return url }
      return URL(filePath: target, relativeTo: directory).standardizedFileURL
    }
    self.app = app ?? (urls.first.map(Self.isWeb) == true ? linksBrowser : nil)
  }

  /// Whether `url` is a web link, not a file
  public static func isWeb(_ url: URL) -> Bool {
    ["http", "https"].contains(url.scheme?.lowercased())
  }

  /// The files among `urls` that are not there
  public var missing: [URL] {
    urls.filter { $0.isFileURL && !FileManager.default.fileExists(atPath: $0.path) }
  }
}
