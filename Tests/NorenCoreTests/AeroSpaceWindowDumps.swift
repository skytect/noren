// The windows AeroSpace recorded to test its window rules (its axDumps directory at 4dd2692, MIT,
// Copyright (c) 2023 Nikita Bobko), cut down to the attributes WindowTraits holds, each with the
// kind AeroSpace gives it: a window is a tile, a dialog floats, a popup is ignored. Dashes in
// titles are plain hyphens.
import NorenCore
import Testing

struct AeroSpaceDump: CustomTestStringConvertible, Sendable {
  let name: String
  let kind: WindowKind
  let traits: WindowTraits

  init(_ name: String, _ kind: WindowKind, _ traits: WindowTraits) {
    self.name = name
    self.kind = kind
    self.traits = traits
  }

  var testDescription: String { name }
}

let aeroSpaceDumps: [AeroSpaceDump] = [
  AeroSpaceDump(
    "1password", .tile,
    WindowTraits(
      bundleID: "com.1password.1password", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Account Name - All Items - 1Password", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: false,
      isAppFocusedWindow: false)),
  AeroSpaceDump(
    "1password_large_type_window", .float,
    WindowTraits(
      bundleID: "com.1password.1password", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Item Name - field name - 1Password", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: false,
      isAppFocusedWindow: false)),
  AeroSpaceDump(
    "1password_mini_window", .float,
    WindowTraits(
      bundleID: "com.1password.1password", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Item Name - 1Password", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "about_this_mac", .float,
    WindowTraits(
      bundleID: "com.apple.SystemProfiler", policy: .accessory, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "", close: .enabled, fullscreen: .absent,
      zoom: .disabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true
    )),
  AeroSpaceDump(
    "alacritty_decorations_buttonless", .tile,
    WindowTraits(
      bundleID: "org.alacritty", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "ta ~", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "apple_calendar", .tile,
    WindowTraits(
      bundleID: "com.apple.iCal", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "CALMainWindow", title: "Calendar", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "apple_calendar_settings", .float,
    WindowTraits(
      bundleID: "com.apple.iCal", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "General", close: .enabled, fullscreen: .absent, zoom: .disabled,
      minimize: .disabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "apple_followup_sign_in_to_a_new_device_confirmation", .ignore,
    WindowTraits(
      bundleID: "com.apple.FollowUpUI", policy: .accessory, level: 25, subrole: "AXStandardWindow",
      identifier: "_NS:24", title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "apple_mail", .tile,
    WindowTraits(
      bundleID: "com.apple.mail", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "Mail.messageViewer.window.1", title: "Inbox - REDACTED - Primary · 64 messages",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "apple_mail_new_email", .tile,
    WindowTraits(
      bundleID: "com.apple.mail", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:41", title: "New Message", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "apple_mail_settings", .float,
    WindowTraits(
      bundleID: "com.apple.mail", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:178", title: "Composing", close: .enabled, fullscreen: .absent,
      zoom: .disabled, minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "archiveutility", .float,
    WindowTraits(
      bundleID: "com.apple.archiveutility", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:8", title: "Archive Utility", close: .disabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "brave", .tile,
    WindowTraits(
      bundleID: "com.brave.Browser", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "New tab - Brave", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "brave_pip", .ignore,
    WindowTraits(
      bundleID: "com.brave.Browser", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Picture-in-picture", close: .disabled, fullscreen: .absent,
      zoom: .disabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true
    )),
  AeroSpaceDump(
    "calculator", .float,
    WindowTraits(
      bundleID: "com.apple.calculator", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "main", title: "Calculator", close: .enabled, fullscreen: .absent,
      zoom: .disabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)
  ),
  AeroSpaceDump(
    "choose_1_5_0", .ignore,
    WindowTraits(
      bundleID: nil, policy: .accessory, level: 0, subrole: "AXStandardWindow", identifier: nil,
      title: "", close: .absent, fullscreen: .absent, zoom: .absent, minimize: .absent,
      isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome", .tile,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "New Tab - Google Chrome", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome_choose_what_to_share_popup", .ignore,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "Choose what to share with meet.google.com", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: false,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome_extensions_popup", .ignore,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome_find_in_page", .ignore,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "Find in page\n    New Tab", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome_pip", .ignore,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Picture-in-picture", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "chrome_sharing_is_in_progress_popup", .ignore,
    WindowTraits(
      bundleID: "com.google.Chrome", policy: .regular, level: 25, subrole: "AXUnknown",
      identifier: nil, title: "meet.google.com is sharing a window.", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: false,
      isAppFocusedWindow: false)),
  AeroSpaceDump(
    "cleanshotx_monitor_1", .ignore,
    WindowTraits(
      bundleID: "pl.maketheweb.cleanshotx", policy: .accessory, level: 103,
      subrole: "AXStandardWindow", identifier: nil, title: "", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "cleanshotx_monitor_2", .ignore,
    WindowTraits(
      bundleID: "pl.maketheweb.cleanshotx", policy: .accessory, level: 103,
      subrole: "AXStandardWindow", identifier: nil, title: "", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "codex", .tile,
    WindowTraits(
      bundleID: "com.openai.codex", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Codex", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "codex_pet_window", .ignore,
    WindowTraits(
      bundleID: "com.openai.codex", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Codex", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "drracket", .tile,
    WindowTraits(
      bundleID: "org.racket-lang.DrRacket", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Untitled - DrRacket", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "emacs", .tile,
    WindowTraits(
      bundleID: "org.gnu.Emacs", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "*doom* - Doom Emacs  -  (109 × 67)", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: true, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "emacs_child_frame_corfu", .ignore,
    WindowTraits(
      bundleID: "org.gnu.Emacs", policy: .regular, level: 0, subrole: "AXFloatingWindow",
      identifier: nil, title: "EmacsCorfuGUI", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "emacs_child_frame_posframe", .ignore,
    WindowTraits(
      bundleID: "org.gnu.Emacs", policy: .regular, level: 0, subrole: "AXFloatingWindow",
      identifier: nil, title: "posframe", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "finder", .tile,
    WindowTraits(
      bundleID: "com.apple.finder", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "FinderWindow", title: "/Users/bobko", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "finder_quick_look", .ignore,
    WindowTraits(
      bundleID: "com.apple.finder", policy: .regular, level: 3, subrole: "Quick Look",
      identifier: nil, title: "Quick Look", close: .enabled, fullscreen: .absent, zoom: .enabled,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "firefox", .tile,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Mozilla Firefox", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "firefox_extensions_popup", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "firefox_mouse_hover_over_extensions_button", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 101, subrole: "AXUnknown",
      identifier: nil, title: "Extensions", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "firefox_mouse_hover_over_tab", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "firefox_non_native_fullscreen", .float,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "Поперечный - ПОП КУЛЬТУРА - YouTube", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "firefox_normal_window_when_non_native_fullscreen_in_background", .float,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Mozilla Firefox", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .disabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "firefox_pinterest_sign_in_with_google", .tile,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Inloggen - Google Accounts", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "firefox_pip", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Picture-in-Picture", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true)
  ),
  AeroSpaceDump(
    "ghostty", .tile,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "TerminalWindowRestoration", title: "~", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_about", .float,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:9", title: "", close: .enabled, fullscreen: .absent, zoom: .disabled,
      minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_check_for_updates_1_dialog", .tile,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "SUStatus", title: "Updating Ghostty", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_check_for_updates_2_alert", .float,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 8, subrole: "AXDialog",
      identifier: "_NS:87", title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_config_error", .float,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 101, subrole: "AXStandardWindow",
      identifier: "_NS:11", title: "Configuration Errors", close: .enabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_quick_terminal", .ignore,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 3, subrole: "AXFloatingWindow",
      identifier: "com.mitchellh.ghostty.quickTerminal", title: "~", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "ghostty_window_decorations_false", .tile,
    WindowTraits(
      bundleID: "com.mitchellh.ghostty", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "TerminalWindowRestoration", title: "~", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "intellij", .tile,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil,
      title:
        "jvm-gradle-sandbox [~/a/jvm-gradle-sandbox] - /Users/bobko/a/jvm-gradle-sandbox/app/src/main/kotlin/jvm/gradle/sandbox/main.kt",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "intellij_background_tasks", .ignore,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 3, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "intellij_context_menu", .ignore,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 101, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "intellij_native_open_window", .float,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 8, subrole: "AXDialog",
      identifier: "open-panel", title: "Open File or Project", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "intellij_quick_doc_popup", .ignore,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 101, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "intellij_rebase_dialog", .float,
    WindowTraits(
      bundleID: "com.jetbrains.intellij", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Rebase", close: .enabled, fullscreen: .absent, zoom: .enabled,
      minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "iphonesimulator", .float,
    WindowTraits(
      bundleID: "com.apple.iphonesimulator", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "iPhone 15 Pro - iOS 17.4",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: true,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "iterm2", .tile,
    WindowTraits(
      bundleID: "com.googlecode.iterm2", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "aerospace", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "iterm2_hotkey_window", .ignore,
    WindowTraits(
      bundleID: "com.googlecode.iterm2", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "aerospace", close: .enabled, fullscreen: .absent, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "iterm2_no_title_bar", .tile,
    WindowTraits(
      bundleID: "com.googlecode.iterm2", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "-zsh", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "jetbrains_toolbox", .ignore,
    WindowTraits(
      bundleID: "com.jetbrains.toolbox", policy: .accessory, level: 101, subrole: "AXSystemDialog",
      identifier: nil, title: "Toolbox", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "karabiner_event_viewer", .tile,
    WindowTraits(
      bundleID: "org.pqrs.Karabiner-EventViewer", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "Karabiner-EventViewer", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "karabiner_settings", .tile,
    WindowTraits(
      bundleID: "org.pqrs.Karabiner-Elements.Settings", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "Karabiner-Elements Settings",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "kitty_quick_access", .ignore,
    WindowTraits(
      bundleID: "net.kovidgoyal.kitty-quick-access", policy: .accessory, level: 100,
      subrole: "AXUnknown", identifier: nil, title: "kitty", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "macos_capslock_popup_safari", .ignore,
    WindowTraits(
      bundleID: "com.apple.Safari", policy: .regular, level: 3, subrole: "AXDialog",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "macos_capslock_popup_textedit", .ignore,
    WindowTraits(
      bundleID: "com.apple.TextEdit", policy: .regular, level: 3, subrole: "AXDialog",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "macos_join_network", .float,
    WindowTraits(
      bundleID: "com.apple.CaptiveNetworkAssistant", policy: .accessory, level: 8,
      subrole: "AXStandardWindow", identifier: "_NS:96", title: "Join Network", close: .enabled,
      fullscreen: .absent, zoom: .disabled, minimize: .disabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "macos_share_window_purple_pill_sublime", .ignore,
    WindowTraits(
      bundleID: "com.sublimetext.4", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: "_NS:8", title: "Window", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "marta", .tile,
    WindowTraits(
      bundleID: "org.yanex.marta", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Marta", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "microsoft_edge", .tile,
    WindowTraits(
      bundleID: "com.microsoft.edgemac", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil,
      title:
        "Danila Poperechny: \"AGENT 813\" | stand-up, 2025 - YouTube - Video playing in picture-in-picture mode - Microsoft Edge",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "microsoft_edge_pip", .float,
    WindowTraits(
      bundleID: "com.microsoft.edgemac", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Picture in Picture", close: .disabled, fullscreen: .absent,
      zoom: .disabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true
    )),
  AeroSpaceDump(
    "mpv_fullscreen", .ignore,
    WindowTraits(
      bundleID: nil, policy: .regular, level: 0, subrole: "AXUnknown", identifier: nil,
      title: "lecture-9-done.mp4 - mpv", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "mpv_windowed", .tile,
    WindowTraits(
      bundleID: nil, policy: .regular, level: 0, subrole: "AXStandardWindow", identifier: nil,
      title: "lecture-9-done.mp4 - mpv", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "nomachine_session_1", .ignore,
    WindowTraits(
      bundleID: "com.nomachine.nxdock", policy: .accessory, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "nomachine_session_2", .float,
    WindowTraits(
      bundleID: "com.nomachine.nxdock", policy: .accessory, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "NoMachine - ubuntu20, Ubuntu 22.04.5 LTS", close: .enabled,
      fullscreen: .absent, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "nomachine_welcome_window_1", .ignore,
    WindowTraits(
      bundleID: "com.nomachine.nxdock", policy: .accessory, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "nomachine_welcome_window_2", .float,
    WindowTraits(
      bundleID: "com.nomachine.nxdock", policy: .accessory, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "NoMachine", close: .enabled, fullscreen: .absent, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "outlook_reminder", .ignore,
    WindowTraits(
      bundleID: "com.microsoft.Outlook", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: "_NS:24", title: "1 Reminder", close: .enabled, fullscreen: .absent,
      zoom: .disabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)
  ),
  AeroSpaceDump(
    "qutebrowser", .tile,
    WindowTraits(
      bundleID: "org.qutebrowser.qutebrowser", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "Change Log - qutebrowser",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "qutebrowser_context_menu", .ignore,
    WindowTraits(
      bundleID: "org.qutebrowser.qutebrowser", policy: .regular, level: 101, subrole: "AXDialog",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "qutebrowser_hide_decoration", .tile,
    WindowTraits(
      bundleID: "org.qutebrowser.qutebrowser", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: nil, title: "Change Log - qutebrowser", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "raycast", .ignore,
    WindowTraits(
      bundleID: "com.raycast.macos", policy: .accessory, level: 8, subrole: "AXSystemDialog",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "raycast_settings", .float,
    WindowTraits(
      bundleID: "com.raycast.macos", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Settings", close: .enabled, fullscreen: .absent, zoom: .disabled,
      minimize: .disabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "safari", .tile,
    WindowTraits(
      bundleID: "com.apple.Safari", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "SafariWindow?IsSecure=false&UUID=DC64557C-318F-4644-8AE3-8925469E902C",
      title: "Start Page", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "safari_pinterest_sign_in_with_google", .float,
    WindowTraits(
      bundleID: "com.apple.Safari", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "SafariWindow?IsSecure=true&UUID=8AADAFED-9F15-4941-978C-21CB142BC0C9",
      title: "Sign in - Google Accounts", close: .enabled, fullscreen: .disabled, zoom: .disabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/01_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: nil, identifier: nil,
      title: nil, close: .absent, fullscreen: .absent, zoom: .absent, minimize: .absent,
      isFocused: nil, isMain: nil, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/02_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/03_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: nil, identifier: nil,
      title: nil, close: .absent, fullscreen: .absent, zoom: .absent, minimize: .absent,
      isFocused: nil, isMain: nil, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/04_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: "AXDialog",
      identifier: nil, title: "Firefox - Sharing Indicator", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/05_apple_controlcenter", .ignore,
    WindowTraits(
      bundleID: "com.apple.controlcenter", policy: .accessory, level: nil, subrole: nil,
      identifier: nil, title: nil, close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: nil, isMain: nil, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/06_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: nil, identifier: nil,
      title: nil, close: .absent, fullscreen: .absent, zoom: .absent, minimize: .absent,
      isFocused: nil, isMain: nil, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "scenario_firefox_google_meet_share_window/07_firefox", .ignore,
    WindowTraits(
      bundleID: "org.mozilla.firefox", policy: .regular, level: nil, subrole: "AXDialog",
      identifier: "_NS:8", title: "Window", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "slack", .tile,
    WindowTraits(
      bundleID: "com.tinyspeck.slackmacgap", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "general (Channel) - redacted - Slack",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "slack_chat_in_a_separate_window", .tile,
    WindowTraits(
      bundleID: "com.tinyspeck.slackmacgap", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "redacted (Thread) - redacted - Slack",
      close: .enabled, fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false,
      isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "slack_huddle_share_screen_draw_on_screen_fake_window", .ignore,
    WindowTraits(
      bundleID: "com.tinyspeck.slackmacgap", policy: .regular, level: 1000,
      subrole: "AXStandardWindow", identifier: nil, title: "Slack", close: .enabled,
      fullscreen: .absent, zoom: .disabled, minimize: .enabled, isFocused: false, isMain: false,
      isAppFocusedWindow: false)),
  AeroSpaceDump(
    "slack_huddle_share_screen_floating_popup", .ignore,
    WindowTraits(
      bundleID: "com.tinyspeck.slackmacgap", policy: .regular, level: 1001,
      subrole: "AXStandardWindow", identifier: nil, title: "Slack", close: .enabled,
      fullscreen: .absent, zoom: .disabled, minimize: .enabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "slack_huddle_share_screen_target_picker", .ignore,
    WindowTraits(
      bundleID: "com.tinyspeck.slackmacgap", policy: .regular, level: 1000,
      subrole: "AXSystemDialog", identifier: nil, title: "", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "spotify", .tile,
    WindowTraits(
      bundleID: "com.spotify.client", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "YONAKA - PREDATOR", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "spotify_miniplayer", .float,
    WindowTraits(
      bundleID: "com.spotify.client", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "On Repeat | Spotify Playlist", close: .disabled, fullscreen: .absent,
      zoom: .disabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true
    )),
  AeroSpaceDump(
    "steam_1", .tile,
    WindowTraits(
      bundleID: "com.valvesoftware.steam.helper", policy: .accessory, level: 0,
      subrole: "AXStandardWindow", identifier: nil, title: "Steam", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "steam_2", .ignore,
    WindowTraits(
      bundleID: "com.valvesoftware.steam", policy: .regular, level: 1, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "sublime_text_4", .tile,
    WindowTraits(
      bundleID: "com.sublimetext.4", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "untitled", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "system_settings", .float,
    WindowTraits(
      bundleID: "com.apple.systempreferences", policy: .regular, level: 0,
      subrole: "AXStandardWindow", identifier: "main", title: "", close: .enabled,
      fullscreen: .absent, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "telegram", .tile,
    WindowTraits(
      bundleID: "com.tdesktop.Telegram", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "‎⁨Saved Messages⁩ - (47104)", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "telegram_image_viewer", .float,
    WindowTraits(
      bundleID: "com.tdesktop.Telegram", policy: .regular, level: 101, subrole: "AXDialog",
      identifier: nil, title: "Media viewer", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "terminal_app", .tile,
    WindowTraits(
      bundleID: "com.apple.Terminal", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:136", title: "bobko - -zsh - 251×77", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "transmission", .tile,
    WindowTraits(
      bundleID: "org.m0k.transmission", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:14", title: "Transmission", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "transmission_torrent_inspector", .float,
    WindowTraits(
      bundleID: "org.m0k.transmission", policy: .regular, level: 0, subrole: "AXFloatingWindow",
      identifier: "_NS:135", title: "Files - Torrent Inspector", close: .enabled,
      fullscreen: .absent, zoom: .enabled, minimize: .disabled, isFocused: true, isMain: false,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vlc_empty", .float,
    WindowTraits(
      bundleID: "org.videolan.vlc", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:122", title: "VLC media player", close: .enabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vlc_fullscreen", .ignore,
    WindowTraits(
      bundleID: "org.videolan.vlc", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vlc_video_playing", .float,
    WindowTraits(
      bundleID: "org.videolan.vlc", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "_NS:122", title: "REDACTED", close: .enabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vs_code", .tile,
    WindowTraits(
      bundleID: "com.microsoft.VSCode", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "CONTRIBUTING.md", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vs_code_nativeFullScreen_false", .tile,
    WindowTraits(
      bundleID: "com.microsoft.VSCode", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Release Notes: 1.127.0", close: .enabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vs_codium", .tile,
    WindowTraits(
      bundleID: "com.vscodium", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Welcome", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "vs_codium_nativeFullScreen_false", .tile,
    WindowTraits(
      bundleID: "com.vscodium", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Release Notes: 1.121.03429", close: .enabled, fullscreen: .absent,
      zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "wisprFlow1", .ignore,
    WindowTraits(
      bundleID: "com.electron.wispr-flow", policy: .accessory, level: 1000, subrole: "AXDialog",
      identifier: nil, title: "Status", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "wisprFlow2", .ignore,
    WindowTraits(
      bundleID: "com.electron.wispr-flow", policy: .regular, level: 1000, subrole: "AXDialog",
      identifier: nil, title: "Status", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "xcode", .tile,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: "Xcode.WorkspaceWindow", title: "AeroSpace - MacWindow.swift", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "xcode_build_succeeded_popup", .ignore,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 101, subrole: "AXSystemDialog",
      identifier: nil, title: "Build Succeeded", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)),
  AeroSpaceDump(
    "xcode_installing_system_components", .float,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: nil, subrole: "AXDialog",
      identifier: nil, title: "Xcode", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "xcode_open_quickly", .ignore,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: "open_quickly", title: "", close: .disabled, fullscreen: .absent, zoom: .enabled,
      minimize: .disabled, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "xcode_quick_actions", .ignore,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: "open_quickly", title: "", close: .disabled, fullscreen: .absent, zoom: .enabled,
      minimize: .disabled, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "xcode_settings", .float,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: nil, title: "General", close: .enabled, fullscreen: .absent, zoom: .enabled,
      minimize: .enabled, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "xcode_welcome_window", .ignore,
    WindowTraits(
      bundleID: "com.apple.dt.Xcode", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: "Welcome", title: "Welcome to Xcode", close: .absent, fullscreen: .absent,
      zoom: .absent, minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "zebar", .ignore,
    WindowTraits(
      bundleID: "com.glzr.zebar", policy: .accessory, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Zebar - glzr-io.starter / vanilla", close: .absent,
      fullscreen: .absent, zoom: .absent, minimize: .absent, isFocused: false, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "zed", .tile,
    WindowTraits(
      bundleID: "dev.zed.Zed", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "AeroSpace - accessibility.swift", close: .enabled,
      fullscreen: .enabled, zoom: .enabled, minimize: .enabled, isFocused: true, isMain: true,
      isAppFocusedWindow: true)),
  AeroSpaceDump(
    "zen_browser", .tile,
    WindowTraits(
      bundleID: "app.zen-browser.zen", policy: .regular, level: 0, subrole: "AXStandardWindow",
      identifier: nil, title: "Zen Browser", close: .enabled, fullscreen: .enabled, zoom: .enabled,
      minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)),
  AeroSpaceDump(
    "zen_browser_pip", .ignore,
    WindowTraits(
      bundleID: "app.zen-browser.zen", policy: .regular, level: 3, subrole: "AXStandardWindow",
      identifier: nil, title: "Picture-in-Picture", close: .enabled, fullscreen: .enabled,
      zoom: .enabled, minimize: .disabled, isFocused: false, isMain: true, isAppFocusedWindow: true)
  ),
]
