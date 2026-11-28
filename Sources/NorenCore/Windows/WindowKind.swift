// What a window an app opens is to the layout: a tile in a column, a window floating over the
// columns, or no window at all (a popup, a tooltip, a menu, a quick terminal), left alone.
//
// The rules are AeroSpace's isWindowHeuristic and isDialogHeuristic
// (Sources/AppBundle/model/AxUiElementWindowType.swift at 4dd2692), ported from its MIT-licensed
// source, Copyright (c) 2023 Nikita Bobko, and checked against the windows AeroSpace recorded for
// them (Tests/NorenCoreTests/AeroSpaceWindowDumps.swift). They read only Accessibility attributes
// an app reports as the window opens, so its title is not relied on: many windows have none yet.

/// How the layout treats a window.
public enum WindowKind: Equatable, Sendable {
  /// A tile in a column
  case tile
  /// Over the columns, at its own size: dialogs, panels, fixed-size windows
  case float
  /// Not a window the layout touches: popups, tooltips, menus, an app's own overlays
  case ignore
}

/// The Accessibility facts about one window that decide its kind, read from its app as it opens.
public struct WindowTraits: Equatable, Sendable {
  /// What an app's activation policy lets it be (NSApplication.ActivationPolicy)
  public enum Policy: Equatable, Sendable {
    case regular, accessory, prohibited
  }

  /// One of a window's title-bar buttons
  public enum Button: Equatable, Sendable {
    case absent, disabled, enabled
  }

  /// The app's bundle id
  public var bundleID: String?
  public var policy: Policy
  /// The window server's level for the window (kCGWindowLayer): 0 for normal windows, 3 for
  /// floating ones; nil when the window server does not list it
  public var level: Int?
  /// kAXSubroleAttribute: AXStandardWindow, AXDialog, AXFloatingWindow, ...
  public var subrole: String?
  /// kAXIdentifierAttribute, the app's own name for the window
  public var identifier: String?
  public var title: String?
  public var close: Button
  public var fullscreen: Button
  /// The green button's zoom, which is not fullscreen
  public var zoom: Button
  public var minimize: Button
  public var isFocused: Bool?
  public var isMain: Bool?
  /// Whether the app names this window as its focused one
  public var isAppFocusedWindow: Bool

  public init(
    bundleID: String?, policy: Policy, level: Int?, subrole: String?, identifier: String?,
    title: String?, close: Button, fullscreen: Button, zoom: Button, minimize: Button,
    isFocused: Bool?, isMain: Bool?, isAppFocusedWindow: Bool
  ) {
    self.bundleID = bundleID
    self.policy = policy
    self.level = level
    self.subrole = subrole
    self.identifier = identifier
    self.title = title
    self.close = close
    self.fullscreen = fullscreen
    self.zoom = zoom
    self.minimize = minimize
    self.isFocused = isFocused
    self.isMain = isMain
    self.isAppFocusedWindow = isAppFocusedWindow
  }
}

/// The apps whose windows the person tiles or floats whatever their traits say (noren.toml's
/// [windows] tile-apps and float-apps, by bundle id).
public struct WindowRules: Equatable, Sendable {
  public var tileApps: Set<String>
  public var floatApps: Set<String>

  public init(tileApps: Set<String> = [], floatApps: Set<String> = []) {
    self.tileApps = tileApps
    self.floatApps = floatApps
  }
}

extension WindowTraits {
  /// The window's kind. A rule naming its app decides between tile and float; it never makes a
  /// tile or a float of what is not a window.
  public func kind(rules: WindowRules = WindowRules()) -> WindowKind {
    guard isWindow else { return .ignore }
    if let bundleID {
      if rules.floatApps.contains(bundleID) { return .float }
      if rules.tileApps.contains(bundleID) { return .tile }
    }
    return isDialog ? .float : .tile
  }

  private var app: KnownApp? { bundleID.flatMap(KnownApp.init(rawValue:)) }

  /// Whether it is a window at all, rather than a popup (AeroSpace's isWindowHeuristic)
  var isWindow: Bool {
    let app = app
    // Apps whose dumps show their popups at another level than normal windows
    let levelTellsPopups: Set<KnownApp> = [
      .slack, .chrome, .braveBrowser, .screenStudio, .cleanShotX, .iterm2, .outlook, .codex,
      .wisprFlow, .finder,
    ]
    if level != 0, let app, levelTellsPopups.contains(app) || app.isFirefox { return false }
    // Quick terminals and Xcode's Open Quickly place and size themselves
    if app == .ghostty && identifier == "com.mitchellh.ghostty.quickTerminal" { return false }
    if app == .xcode && identifier == "open_quickly" { return false }
    if app == .iterm2 && fullscreen == .absent { return false }
    if policy == .accessory && close == .absent && app != .steam { return false }
    // Emacs child frames (completion popups)
    if app == .emacs && subrole == "AXFloatingWindow" { return false }
    guard app?.isFirefox == true else { return isWindowByButtonsOrSubrole }
    return hasAnyButton || isFocusedSomehow || subrole == "AXStandardWindow"
  }

  /// AeroSpace's rule for every app but Firefox (its isWindowHeuristicOld): a window with no
  /// button that says it is not focused, is not standard and has no title (or "Window", the
  /// screen-sharing indicator's) is a popup; otherwise standard, dialog and floating windows are
  /// windows. A window that does not say whether it is focused is not taken for unfocused.
  private var isWindowByButtonsOrSubrole: Bool {
    let saysUnfocused = isFocused == false && isMain == false && !isAppFocusedWindow
    let untitled = (title ?? "").isEmpty || title == "Window"
    if !hasAnyButton && saysUnfocused && subrole != "AXStandardWindow" && untitled {
      return false
    }
    return subrole == "AXStandardWindow" || subrole == "AXDialog" || subrole == "AXFloatingWindow"
  }

  private var hasAnyButton: Bool {
    close != .absent || fullscreen != .absent || zoom != .absent || minimize != .absent
  }

  private var isFocusedSomehow: Bool {
    isFocused == true || isMain == true || isAppFocusedWindow
  }

  /// Whether a window floats rather than tiles (AeroSpace's isDialogHeuristic): one that is not a
  /// standard window, or that cannot go fullscreen, as it is not made to be big
  var isDialog: Bool {
    let app = app
    if app == .onePassword && level != 0 { return true }
    if app == .iphoneSimulator || app == .photoBooth { return true }
    // A qutebrowser window without decorations reports AXDialog
    if subrole != "AXStandardWindow" && app != .qutebrowser { return true }
    // Firefox's picture in picture has no minimize button
    if app?.isFirefox == true && minimize != .enabled { return true }
    if app == .ghostty { return fullscreen != .enabled && close == .enabled }
    // Apps whose ordinary windows can hide or lack the fullscreen button
    let fullscreenOptional: Set<KnownApp> = [
      .gimp, .chrome, .activityMonitor, .alacritty, .kitty, .wezterm, .qutebrowser, .iterm2,
      .emacs, .vscode, .vscodium, .steam,
    ]
    if fullscreen != .enabled, !(app.map(fullscreenOptional.contains) ?? false) { return true }
    return false
  }
}

/// The apps the rules name, by bundle id (AeroSpace's KnownBundleId).
private enum KnownApp: String {
  case onePassword = "com.1password.1password"
  case activityMonitor = "com.apple.ActivityMonitor"
  case alacritty = "org.alacritty"
  case braveBrowser = "com.brave.Browser"
  case chrome = "com.google.Chrome"
  case cleanShotX = "pl.maketheweb.cleanshotx"
  case codex = "com.openai.codex"
  case emacs = "org.gnu.Emacs"
  case finder = "com.apple.finder"
  case ghostty = "com.mitchellh.ghostty"
  case gimp = "org.gimp.gimp-2.10"
  case iphoneSimulator = "com.apple.iphonesimulator"
  case iterm2 = "com.googlecode.iterm2"
  case kitty = "net.kovidgoyal.kitty"
  case outlook = "com.microsoft.Outlook"
  case photoBooth = "com.apple.PhotoBooth"
  case qutebrowser = "org.qutebrowser.qutebrowser"
  case screenStudio = "com.timpler.screenstudio"
  case slack = "com.tinyspeck.slackmacgap"
  case steam = "com.valvesoftware.steam.helper"
  case wezterm = "com.github.wez.wezterm"
  case wisprFlow = "com.electron.wispr-flow"
  case xcode = "com.apple.dt.Xcode"
  case zenBrowser = "app.zen-browser.zen"
  case firefox = "org.mozilla.firefox"
  case firefoxDeveloperEdition = "org.mozilla.firefoxdeveloperedition"
  case firefoxNightly = "org.mozilla.nightly"
  case vscode = "com.microsoft.VSCode"
  case vscodium = "com.vscodium"

  var isFirefox: Bool {
    self == .firefox || self == .firefoxDeveloperEdition || self == .firefoxNightly
      || self == .zenBrowser
  }
}
