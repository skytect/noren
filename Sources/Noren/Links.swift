// noren as the Mac's browser (Info.plist declares http and https): a link macOS hands it goes on to
// the browser [links] names, behind the app it was clicked in when that app keeps the focus
// (LinksConfig.raisesBrowser). A browser may ask to come forward anyway, as some do for every
// link; macOS lets an app in front only when the open asked for it, so it stays behind.
//
// macOS brings noren forward as it hands over the link, so a link that opens behind gives the
// focus back to the app it was clicked in.
//
// The handler is set at start, after launch: a link that launches noren itself is not taken. noren
// runs from login, so that is only a link in the first moments after it starts.
import AppKit
import NorenCore
import os

final class Links: NSObject, Part {
  private let browser: String
  private let config: LinksConfig
  private let log = Logger(subsystem: "local.noren", category: "links")

  init(browser: String, config: LinksConfig) {
    self.browser = browser
    self.config = config
  }

  func start() {
    NSAppleEventManager.shared().setEventHandler(
      self, andSelector: #selector(handle(getURL:reply:)),
      forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
  }

  @objc private func handle(getURL event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
    guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
      let url = URL(string: text)
    else { return }
    let opener = event.attributeDescriptor(forKeyword: keySenderPIDAttr).flatMap {
      NSRunningApplication(processIdentifier: $0.int32Value)
    }
    let raises = config.raisesBrowser(openedBy: opener?.bundleIdentifier)
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) else {
      log.error("no app \(self.browser, privacy: .public) to open links in")
      return
    }
    log.notice(
      "a link from \(opener?.bundleIdentifier ?? "unknown", privacy: .public), \(raises ? "in front" : "behind", privacy: .public)"
    )
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = raises
    NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) {
      [log, browser] _, error in
      if let error {
        log.error("opening a link in \(browser, privacy: .public): \(error.localizedDescription)")
      }
    }
    if !raises, let opener, NSApp.isActive {
      NSApp.yieldActivation(to: opener)
      opener.activate()
    }
  }
}
