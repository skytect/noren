# The AeroSpace inside Noren.app: AeroSpace built from a pinned commit of main, with the fixes it
# does not have yet (below), and noren's default config (assets/aerospace.toml) as the config it
# runs with while the user has none. Same layout as nixpkgs' aerospace:
# $out/Applications/AeroSpace.app and $out/bin/aerospace, plus man pages and shell completions.
#
# Upstream builds the app with xcodebuild and the CLI with SwiftPM (build-release.sh). Xcode is
# not in nixpkgs, so both are built here with SwiftPM: the app is the package's AeroSpaceApp
# product (the same sources Xcode builds) put into a bundle by hand, with the Info.plist keys
# upstream's Xcode project generates. Both binaries get the same build info section
# (version, commit), since the CLI warns when the app's differs.
#
# Bump: set rev and version, empty both hashes and build; the errors give the new ones. Drop a
# patch once upstream has it.
{
  lib,
  stdenv,
  fetchFromGitHub,
  swift,
  swiftpm,
  fetchSwiftPMDeps,
  apple-sdk_26,
  asciidoctor,
  complgen,
  installShellFiles,
  libicns,
  versionCheckHook,
}:
let
  rev = "d69a64d833ca2cfe0e088cfae8e5e9751ec9eff3";
  # Upstream's MACOS_MIN_DEPLOYMENT_TARGET (versions.sh)
  minMacos = "13";
  # Focus fixes, both found with a screenshot tool's area captures:
  # - native-tabs-only (https://github.com/nikitabobko/AeroSpace/discussions/2414): the native tab
  #   heuristic takes only a window still there for the background tab. An area selection overlay
  #   closing as the editor shows passed for a tab swap: the editor took the overlay's id, which was
  #   then dropped, as if the focused window had closed.
  # - focus-after-close (https://github.com/nikitabobko/AeroSpace/discussions/2351 and 2415): when
  #   the key window leaves the screen (closed, minimized, its app hidden or quit), macOS picks the
  #   next key window itself: another window of the same app, maybe on a hidden workspace, or the
  #   app used before, maybe one with no window. AeroSpace followed that pick to its workspace; it
  #   now keeps its focus on the workspace, the window it focuses next, and gives macOS that window.
  # And monitor-geometry (https://github.com/nikitabobko/AeroSpace/pull/2405 at e948c6a, as is): a
  # monitor's size was taken again only when the number of monitors changed, so a screen that took
  # another's place at the same corner (unplugging an external display) kept that display's size.
  # And external-drag (noren's own): presses macOS does not count as the button down, so AeroSpace
  # laid the dragged window back in its tile at every move: noren's modifier drag, which takes the
  # press before macOS sees it, and a finger on a touchscreen, whose window drags the window server
  # makes with no mouse event at all. noren's local.noren.drag and local.noren.touch .began and
  # .ended notifications stand for the button meanwhile; a window held only by a finger is dropped
  # where its middle is, as the pointer stays put.
  # And window-glide (noren's own): the frames a layout gives windows are told to noren's Dock
  # payload before they are set, so it can glide the windows there (Dock/glide.m); not at
  # AeroSpace's start, whose layout of every window on the visible workspaces noren undoes.
  # And fast-queries (noren's own; https://github.com/nikitabobko/AeroSpace/issues/104): list-* and
  # config answer from the model as it is, without the refresh session every other command runs, so
  # noren's queries after each event no longer hold up the next key's command.
  # And lazy-unbind-stack (noren's own): each unbind named its whole call stack, for one crash
  # message; every refresh rebinds each workspace with a monitor assigned, so a quick second key
  # waited on those names. The return addresses are kept, and named only for the message.
  # And key-window (https://github.com/nikitabobko/AeroSpace/pull/2399, for issue #101; the
  # SkyLight calls looked up at run time instead of linked): activating an app keys the window
  # macOS last had key, not the one asked for, often one on the other monitor, and AeroSpace
  # followed it there; with more than one monitor the asked-for window is now keyed by its id, as
  # yabai does. The raise before it waits for the app; a window focused meanwhile is not undone by
  # keying or activating the earlier one late.
  # And serve-after-startup (noren's own): the socket answered before AeroSpace had found the
  # windows at its start, so a client connecting then listed only some, and was told of the rest
  # as windows just opened; it now answers once every window is in the model.
  # And tile-sizes (noren's own): list-windows tells each tiled window's place in its workspace's
  # tree with the rects the last layout gave it and the containers above it, and the size its app
  # settled at when last asked for one (a size larger than asked counts once a read 0.3 s later
  # agrees, as an app may still be on its way from its old size); a layout-changed event goes out
  # when a visible workspace's tiles change or an app keeps a window larger than asked. noren turns a
  # container whose windows cannot all fit into an accordion, and back (Overflow.swift).
  # And workspace-trees (noren's own): `%{workspace-tiling-tree}` prints a workspace's tiling tree as
  # JSON, its containers' layouts, children in order and weights, the windows by window server id,
  # and `restore-tree` builds a workspace's tree from one in the one layout its refresh makes, so
  # noren brings back each workspace's order, nesting and sizes after AeroSpace or the Mac restarts
  # (TilingTree.swift, WorkspacePlacements.swift), with no window seen moving.
  # And close-keeps-window (noren's own): `close` dropped the window from the model as soon as it
  # pressed the close button, and `close --quit-if-last-window` every window of the app once it
  # asked it to quit, before either was gone. An app that kept it open (a prompt to save changes)
  # had it found again as a new window, put on the focused workspace, its own left empty, and macOS
  # kept the focus on it there, so going back to that workspace bounced back. The window now stays
  # until it is gone, as when the app closes it itself.
  # And fewer-ax-reads (noren's own): AeroSpace asked apps for what it knew already. Every layout
  # set every window's frame, mostly the one it had, and noren's tile-sizes read each size back;
  # hiding a workspace's windows asked each where it was, though only a floating window goes back
  # there (a tiled one gets its tile); every refresh asked each window whether it was still there
  # before reading the app's list of them. An app slow to answer Accessibility (a browser, about a
  # second a request) made leaving a workspace with four of its windows take over 20 s, and held
  # up every command after it. A window the window server already shows at its frame is not asked
  # to take it, a tiled window's place is the frame the last layout gave it, and only the windows
  # an app no longer lists are asked. And each command began by asking the frontmost app for its
  # focused window, behind whatever it had been asked before; it now takes the window the app last
  # told by its focused-window notification, asking only for a window AeroSpace does not have.
  # And unhide-visible-only (noren's own): `onHideApp` looped over every app calling `unhide()` and
  # force-focused `prevFocus` whenever a single hidden app matched it — switching workspaces when a
  # background app hid itself, spamming ShowService across all apps, and breaking on Cmd+Alt+H or
  # focus-after-close. It now targets only the notification's regular hidden app (skipping the lock
  # screen), delegates to `onNotif` when auto-unhide is off, and only re-focuses if the hidden app
  # owned the currently focused window on a visible workspace.
  # And overlays (noren's own): a window its app keeps over the others on every Space (the screen
  # highlights and controls of an app using the computer, a picture in picture) was a floating
  # window of the workspace it opened on, put in a screen corner with the rest of it whenever
  # another workspace showed. The window server's tag for every Space now tells it, and it is no
  # window to lay out, whatever its app.
  patches = [
    ./native-tabs-only.patch
    ./focus-after-close.patch
    ./monitor-geometry.patch
    ./external-drag.patch
    ./window-glide.patch
    ./fast-queries.patch
    ./lazy-unbind-stack.patch
    ./key-window.patch
    ./serve-after-startup.patch
    ./tile-sizes.patch
    ./workspace-trees.patch
    ./close-keeps-window.patch
    ./fewer-ax-reads.patch
    ./system-dialog-windows.patch
    ./safe-stub-and-termination.patch
    ./unhide-visible-only.patch
    ./overlays.patch
  ];
  # The version both binaries report: upstream's, and the patches' digest. noren restarts the
  # AeroSpace running when it reports another version than its command (BundledAeroSpace.swift),
  # so a change to the patches alone counts as another build too.
  buildVersion =
    let
      digest = builtins.hashString "sha256" (lib.concatMapStrings (builtins.hashFile "sha256") patches);
    in
    "${version}+${builtins.substring 0 8 digest}";
  version = "0.21.3-Beta-unstable-2026-11-24";
in
stdenv.mkDerivation (finalAttrs: {
  pname = "aerospace";
  inherit version patches;

  src = fetchFromGitHub {
    owner = "nikitabobko";
    repo = "AeroSpace";
    inherit rev;
    hash = "sha256-lKgvQRngHz5wuFYf+XPv4sZddk9ADJbOSK5gwP1bmEI=";
  };

  swiftpmDeps = fetchSwiftPMDeps {
    inherit (finalAttrs) pname version src;
    hash = "sha256-tpdonLti9fB3J37STn1w6vmVFFBV+ebdhFH+QEb7odE=";
  };

  strictDeps = true;

  nativeBuildInputs = [
    swift
    swiftpm
    asciidoctor
    complgen
    installShellFiles
    libicns
  ];

  buildInputs = [
    apple-sdk_26
  ];

  env.SWIFTPM_MACOS_MIN_DEPLOYMENT_TARGET = minMacos;

  # Build against SDK 26 (upstream's release uses 26.5). nixpkgs' swift propagates SDK 27, where
  # SwiftUI's @State is a macro whose plugin (libSwiftUIMacros) ships only inside Xcode, so
  # `@State` fails with "plugin for module 'SwiftUIMacros' not found". The newest SDK among the
  # inputs wins, so this one is chosen by hand.
  preConfigure = ''
    export DEVELOPER_DIR=${apple-sdk_26}
    export SDKROOT=${apple-sdk_26.sdkroot}
  '';

  # Read by both binaries from this section (Sources/Common/buildInfo.swift): version, commit,
  # short commit
  preBuild = ''
    printf '%s\n%s\n%s\n' ${buildVersion} ${rev} ${builtins.substring 0 7 rev} > "$NIX_BUILD_TOP/build-info.txt"
    appendToVar swiftpmFlags -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __aero_build \
      -Xlinker "$NIX_BUILD_TOP/build-info.txt"
  '';

  # Man pages and completions, as upstream's build-docs.sh (build-man) and build-shell-completion.sh
  postBuild = ''
    mkdir man
    cp -r docs/*.adoc docs/assets docs/util docs/config-examples man/
    (cd man && asciidoctor -b manpage aerospace*.adoc)
    # gman renders bare .~ and /~ as ligatures
    sed -E -i 's|\.~|\.\\[ti]|g; s|/~|/\\[ti]|g' man/aerospace-test.1

    mkdir completions
    for target in "--bash aerospace" "--fish aerospace.fish" "--zsh _aerospace"; do
      complgen ''${target% *} "completions/''${target#* }" grammar/commands-bnf-grammar.txt
    done
  '';

  installPhase = ''
    runHook preInstall
    binPath="$(swiftpmBinPath)"
    install -Dm755 "$binPath/aerospace" "$out/bin/aerospace"

    app="$out/Applications/AeroSpace.app/Contents"
    install -Dm755 "$binPath/AeroSpaceApp" "$app/MacOS/AeroSpace"
    install -Dm644 ${../../assets/aerospace.toml} "$app/Resources/default-config.toml"
    png2icns "$app/Resources/AppIcon.icns" resources/Assets.xcassets/AppIcon.appiconset/icon.png
    cat > "$app/Info.plist" <<PLIST
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleDevelopmentRegion</key><string>en</string>
      <key>CFBundleExecutable</key><string>AeroSpace</string>
      <key>CFBundleIconFile</key><string>AppIcon</string>
      <key>CFBundleIdentifier</key><string>bobko.aerospace</string>
      <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
      <key>CFBundleName</key><string>AeroSpace</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleShortVersionString</key><string>${buildVersion}</string>
      <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
      <key>LSMinimumSystemVersion</key><string>${minMacos}.0</string>
      <key>LSUIElement</key><true/>
    </dict>
    </plist>
    PLIST
    echo -n "APPL????" > "$app/PkgInfo"

    installManPage man/*.1
    installShellCompletion --bash completions/aerospace
    installShellCompletion --fish completions/aerospace.fish
    installShellCompletion --zsh completions/_aerospace
    runHook postInstall
  '';

  # noren's tests of its patches, in a debug build as upstream runs them (`@testable import`); Swift Testing
  # without XCTest, which nixpkgs does not have on macOS
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    local flagsArray=(-j "$NIX_BUILD_CORES" -c debug --disable-xctest)
    concatTo flagsArray swiftpmFlags swiftpmFlagsArray
    # AxWindowKindTest finds axDumps by walking up to .git, and without one never stops
    mkdir -p .git
    TERM=dumb swift test --disable-sandbox "''${flagsArray[@]}" --filter "NorenSizeReadsTest|NorenTreesTest|NorenFocusCacheTest|NorenOverlaysTest|AxWindowKindTest"
    runHook postCheck
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  # The app answers --version without starting (Sources/AppBundle/initAppBundle.swift)
  postInstallCheck = ''
    [ "$(timeout 30 "$out/Applications/AeroSpace.app/Contents/MacOS/AeroSpace" --version)" = "${buildVersion} ${rev}" ]
  '';

  meta = {
    description = "i3-like tiling window manager for macOS";
    homepage = "https://github.com/nikitabobko/AeroSpace";
    license = lib.licenses.mit;
    mainProgram = "aerospace";
    platforms = lib.platforms.darwin;
  };
})
